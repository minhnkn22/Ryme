// Automatic foreground incremental 5-minute stress day cache.
//
// Reads retained beats in slot-grid-aligned hourly chunks off the UI isolate,
// persists raw scores (0..30 tenths) and nullable motion flags in
// `ryme_stress_day`, and reapplies workout masks on read so session edits and
// deletions still take effect after raw retention prunes beats.
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;

import '../compute/derivation_engine.dart' show kAlgoVersion;
import '../data/day_label.dart';
import '../data/db.dart';
import '../data/series_codec.dart';
import '../sync/reset_gate.dart';
import 'rr_history.dart' show StressChunkResult, scoreStressChunk;
import 'stress_day.dart';

const int _kHourSec = 3600;
const int _kDefaultLookbackDays = 7;
const int _kMaxDiscoverDays = 366;
const int _kMaxStampRetries = 3;

/// Bumped strictly when a cache write persists a changed stress day row.
final ValueNotifier<int> stressCacheRevision = ValueNotifier<int>(0);

Future<void>? _inFlightCatchUp;
bool _catchUpJoined = false;

/// Test seams — always null in production.
@visibleForTesting
Future<StressChunkResult> Function({
  required int dayStart,
  required int chunkStart,
  required int chunkEnd,
})?
debugStressChunkScorer;

@visibleForTesting
Future<int?> Function()? debugLastDecodedRecTs;

@visibleForTesting
Future<void> Function()? debugBeforeStressCommit;

@visibleForTesting
bool get debugStressCatchUpInFlight => _inFlightCatchUp != null;

@visibleForTesting
void resetStressCacheForTest() {
  _inFlightCatchUp = null;
  _catchUpJoined = false;
  debugStressChunkScorer = null;
  debugLastDecodedRecTs = null;
  debugBeforeStressCommit = null;
}

/// Foreground incremental stress catch-up driven by the band's data edge
/// ([LocalDb.lastDecodedRecTs]), never wall time.
///
/// Coalesces concurrent calls into a single in-flight future and always
/// releases state in `finally` so no sticky latch can leak on error.
Future<void> catchUpStressCache() {
  final active = _inFlightCatchUp;
  if (active != null) {
    _catchUpJoined = true;
    return active;
  }
  late final Future<void> run;
  run = _runCatchUp().whenComplete(() {
    if (identical(_inFlightCatchUp, run)) {
      _inFlightCatchUp = null;
    }
    _catchUpJoined = false;
  });
  _inFlightCatchUp = run;
  return run;
}

/// Reads the cached stress day for [day], applying current workout masks on
/// read. When [refresh] is true, incrementally updates [day] from retained
/// beats and the latest `day_result` motion curve before returning.
Future<StressDay?> readStressDay(String day, {bool refresh = false}) async {
  final currentStart = localDayStartSec(day);
  final currentEnd = localDayEndSec(day);
  if (currentStart == null || currentEnd == null || currentEnd <= currentStart) {
    return null;
  }

  if (refresh) {
    final changed = await _syncDay(day);
    if (changed) {
      stressCacheRevision.value = stressCacheRevision.value + 1;
    }
  }

  final row = await LocalDb.rymeStressDay(day);
  if (row == null) return null;

  final start = (row['start_sec'] as num?)?.toInt();
  final end = (row['end_sec'] as num?)?.toInt();
  final throughTs = (row['through_ts'] as num?)?.toInt();
  final slotsJson = row['slots'] as String?;
  final isFinal = ((row['final'] as num?)?.toInt() ?? 0) != 0;
  if (start == null ||
      end == null ||
      throughTs == null ||
      slotsJson == null ||
      end <= start) {
    return null;
  }

  final expectedSlots = stressSlotCount(start, end);
  final decoded = decodeStoredStressSlots(
    slotsJson,
    expectedSlots: expectedSlots,
  );
  if (decoded == null) return null;

  final sessions = await LocalDb.rymeSessionsOverlapping(start, end);
  return buildStressDay(
    day: day,
    start: start,
    end: end,
    throughTs: throughTs,
    rawScores: decoded.scores,
    motionFlags: decoded.motion,
    isFinal: isFinal,
    sessions: sessions,
  );
}

Future<int?> _readEdgeSec() =>
    debugLastDecodedRecTs != null
        ? debugLastDecodedRecTs!()
        : LocalDb.lastDecodedRecTs();

Future<void> _runCatchUp() async {
  var extraPasses = 0;
  while (true) {
    final resetGen = ResetGate.generation;
    if (ResetGate.active) return;

    final startEdge = await _readEdgeSec();
    final startStoreGen = LocalDb.storeGeneration;
    if (startEdge == null || startEdge <= 0) return;

    final identity = await LocalDb.storeIdentity();
    if (ResetGate.changedSince(resetGen)) return;

    final prunedBefore = await LocalDb.getCursorInt(
      LocalDb.kDecodedPrunedBeforeCursor,
    );
    if (ResetGate.changedSince(resetGen)) return;

    final days = _discoverRetainedDays(
      edgeSec: startEdge,
      prunedBefore: prunedBefore,
    );
    var anyChanged = false;
    for (final day in days) {
      if (ResetGate.changedSince(resetGen)) return;
      final changed = await _syncDay(
        day,
        prefetchedEdge: startEdge,
        prefetchedPrunedBefore: prunedBefore,
        prefetchedIdentity: identity,
        prefetchedResetGen: resetGen,
      );
      if (changed) anyChanged = true;
    }

    if (anyChanged && !ResetGate.changedSince(resetGen)) {
      stressCacheRevision.value = stressCacheRevision.value + 1;
    }

    if (!_catchUpJoined || extraPasses >= 2) break;
    _catchUpJoined = false;

    // A concurrent caller arrived mid-pass: recheck once only if new data
    // actually landed since we started.
    final endEdge = await _readEdgeSec();
    if (endEdge == startEdge && LocalDb.storeGeneration == startStoreGen) {
      break;
    }
    extraPasses++;
  }
}

/// Discovers local calendar days from oldest retained to [edgeSec]'s local day.
///
/// When [prunedBefore] is present, walks back from the edge day down to the
/// prune cutoff; otherwise bounds to the edge day plus the preceding 7 local
/// dates.
List<String> _discoverRetainedDays({
  required int edgeSec,
  required int? prunedBefore,
}) {
  final edgeDay = dayLabelOf(
    DateTime.fromMillisecondsSinceEpoch(edgeSec * 1000, isUtc: true).toLocal(),
  );
  final days = <String>[];

  if (prunedBefore != null && prunedBefore > 0) {
    var cursorDay = edgeDay;
    for (var i = 0; i < _kMaxDiscoverDays; i++) {
      final dayEnd = localDayEndSec(cursorDay);
      if (dayEnd == null || dayEnd <= prunedBefore) break;
      days.add(cursorDay);
      final dayStart = localDayStartSec(cursorDay);
      if (dayStart != null && dayStart <= prunedBefore) break;
      final prev = dayLabelBefore(cursorDay, 1);
      if (prev == null) break;
      cursorDay = prev;
    }
  } else {
    for (var back = 0; back <= _kDefaultLookbackDays; back++) {
      final d = dayLabelBefore(edgeDay, back);
      if (d != null) days.add(d);
    }
  }

  return days.reversed.toList(growable: false);
}

typedef _ParsedStamp = ({
  String? identity,
  int? generation,
  int? revisionSum,
  int? revisionMax,
  String? motionStamp,
  Map<int, String> hourStamps,
});

_ParsedStamp _parseInputStamp(String? raw) {
  if (raw == null || raw.isEmpty) {
    return (
      identity: null,
      generation: null,
      revisionSum: null,
      revisionMax: null,
      motionStamp: null,
      hourStamps: const {},
    );
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return (
        identity: null,
        generation: null,
        revisionSum: null,
        revisionMax: null,
        motionStamp: null,
        hourStamps: const {},
      );
    }
    final rawHours = decoded['hours'];
    final hours = <int, String>{};
    if (rawHours is Map) {
      for (final e in rawHours.entries) {
        final idx = int.tryParse(e.key.toString());
        if (idx != null && e.value is String) {
          hours[idx] = e.value as String;
        }
      }
    }
    return (
      identity: decoded['id'] as String?,
      generation: (decoded['gen'] as num?)?.toInt(),
      revisionSum: (decoded['sum'] as num?)?.toInt(),
      revisionMax: (decoded['max'] as num?)?.toInt(),
      motionStamp: decoded['motion'] as String?,
      hourStamps: hours,
    );
  } catch (_) {
    return (
      identity: null,
      generation: null,
      revisionSum: null,
      revisionMax: null,
      motionStamp: null,
      hourStamps: const {},
    );
  }
}

String _encodeInputStamp({
  required String identity,
  required int generation,
  required int revisionSum,
  required int revisionMax,
  required String motionStamp,
  required Map<int, String> hourStamps,
}) {
  final sortedKeys = hourStamps.keys.toList()..sort();
  return jsonEncode(<String, Object?>{
    'id': identity,
    'gen': generation,
    'sum': revisionSum,
    'max': revisionMax,
    'motion': motionStamp,
    'hours': <String, String>{
      for (final k in sortedKeys) '$k': hourStamps[k]!,
    },
  });
}

String _motionStampOf(Map<String, dynamic>? dayRow) {
  if (dayRow == null) return 'none';
  final algo = (dayRow['algo_version'] as num?)?.toInt() ?? 0;
  final computedAt = (dayRow['computed_at'] as num?)?.toInt() ?? 0;
  final finalized = (dayRow['finalized'] as num?)?.toInt() ?? 0;
  final payloadLen = (dayRow['payload_json'] as String?)?.length ?? 0;
  return '$algo:$computedAt:$finalized:$payloadLen';
}

String _chunkRevStamp(
  Map<int, int> dayRevs,
  int chunkStart,
  int chunkEnd,
) {
  if (dayRevs.isEmpty || chunkEnd <= chunkStart) return '';
  final lo = math.max(0, chunkStart - 3);
  final firstBucket = lo ~/ 900;
  final lastBucket = (chunkEnd + 3) ~/ 900;
  final parts = <String>[];
  for (var b = firstBucket; b <= lastBucket; b++) {
    final rev = dayRevs[b];
    if (rev != null && rev != 0) {
      parts.add('$b:$rev');
    }
  }
  return parts.join(',');
}

Future<Map<int, bool>> _extractMotionFlagsOffIsolate(
  String payloadJson, {
  required int start,
  required int end,
}) {
  return Isolate.run(() => _decodeMotionFromPayload(payloadJson, start, end));
}

Map<int, bool> _decodeMotionFromPayload(
  String payloadJson,
  int start,
  int end,
) {
  final decoded = SeriesCodec.decodePayloadJson(payloadJson);
  if (decoded == null) return const {};
  return motionFlagsFromActivityCurve(
    decoded['activity_curve'],
    start: start,
    end: end,
  );
}

/// Synchronises a single [day] in `ryme_stress_day`. Returns true iff a
/// changed row was durably committed.
Future<bool> _syncDay(
  String day, {
  int? prefetchedEdge,
  int? prefetchedPrunedBefore,
  String? prefetchedIdentity,
  int? prefetchedResetGen,
}) async {
  final currentStart = localDayStartSec(day);
  final currentEnd = localDayEndSec(day);
  if (currentStart == null || currentEnd == null || currentEnd <= currentStart) {
    return false;
  }

  for (var attempt = 0; attempt < _kMaxStampRetries; attempt++) {
    final resetGen = prefetchedResetGen ?? ResetGate.generation;
    if (ResetGate.active || ResetGate.changedSince(resetGen)) return false;

    final identity = prefetchedIdentity ?? await LocalDb.storeIdentity();
    final guard = (generation: resetGen, identity: identity);
    final edgeSec = prefetchedEdge ?? await _readEdgeSec();
    final prunedBefore =
        prefetchedPrunedBefore ??
        await LocalDb.getCursorInt(LocalDb.kDecodedPrunedBeforeCursor);

    final existingRow = await LocalDb.rymeStressDay(day);
    final fpBefore = await LocalDb.inputDayFingerprint(day);
    final dayResultRow = await LocalDb.dayResult(day);
    final motionStamp = _motionStampOf(dayResultRow);

    if (ResetGate.changedSince(resetGen)) return false;

    // Decode existing row if valid.
    int? savedStart;
    int? savedEnd;
    int? savedThroughTs;
    var savedFinal = false;
    int? savedAlgo;
    int? savedCacheVersion;
    StoredStressSlots? savedSlots;
    _ParsedStamp? savedStamp;

    if (existingRow != null) {
      final s = (existingRow['start_sec'] as num?)?.toInt();
      final e = (existingRow['end_sec'] as num?)?.toInt();
      final t = (existingRow['through_ts'] as num?)?.toInt();
      final rawJson = existingRow['slots'] as String?;
      if (s != null && e != null && t != null && rawJson != null && e > s) {
        final decoded = decodeStoredStressSlots(
          rawJson,
          expectedSlots: stressSlotCount(s, e),
        );
        if (decoded != null) {
          savedStart = s;
          savedEnd = e;
          savedThroughTs = t.clamp(s, e);
          savedFinal = ((existingRow['final'] as num?)?.toInt() ?? 0) != 0;
          savedAlgo = (existingRow['algo'] as num?)?.toInt();
          savedCacheVersion = (existingRow['cache_version'] as num?)?.toInt();
          savedSlots = decoded;
          savedStamp = _parseInputStamp(existingRow['input_stamp'] as String?);
        }
      }
    }

    // Determine axis bounds: never reinterpret a saved row under shifted
    // midnights. On a timezone mismatch, recompute on current bounds only when
    // the full current day is still retained; otherwise keep saved bounds.
    final bool tzMismatch =
        savedSlots != null &&
        (savedStart != currentStart || savedEnd != currentEnd);
    final bool canRecomputeFullCurrent =
        edgeSec != null &&
        edgeSec > currentStart &&
        (prunedBefore == null || currentStart >= prunedBefore);

    final bool keepSavedAxis = tzMismatch && !canRecomputeFullCurrent;
    final bool resetAxisFromScratch = tzMismatch && canRecomputeFullCurrent;

    final int axisStart = keepSavedAxis ? savedStart! : currentStart;
    final int axisEnd = keepSavedAxis ? savedEnd! : currentEnd;
    final int slotCount = stressSlotCount(axisStart, axisEnd);

    // Null band edge supplies no new beat observations. We may still update
    // motion flags on an existing row if day_result updated.
    final int edgeThrough = completedThroughTs(
      start: axisStart,
      end: axisEnd,
      edgeSec: edgeSec,
    );
    final int baseThrough =
        (savedSlots != null && !resetAxisFromScratch)
            ? savedThroughTs!
            : axisStart;
    final int targetThrough = math.max(baseThrough, edgeThrough).clamp(
      axisStart,
      axisEnd,
    );
    final bool fullyPruned = prunedBefore != null && axisEnd <= prunedBefore;
    final bool edgePassedEnd = edgeSec != null && edgeSec >= axisEnd;
    final bool targetFinal;
    if (edgeSec == null) {
      targetFinal = savedSlots != null && !resetAxisFromScratch && savedFinal;
    } else if (edgePassedEnd) {
      targetFinal = true;
    } else if (savedSlots != null &&
        !resetAxisFromScratch &&
        savedFinal &&
        fullyPruned) {
      targetFinal = true;
    } else {
      targetFinal = false;
    }

    // If there is no cached row yet and no retained observations on this day,
    // skip without writing an empty row. A ±3s cross-midnight pad can never
    // hold a 240–300s block (≥200 beats) on its own when the day itself has
    // zero input revisions.
    if (savedSlots == null) {
      if (edgeSec == null || edgeSec <= axisStart) {
        return false;
      }
      if (prunedBefore != null && axisEnd <= prunedBefore) {
        return false;
      }
      if (fpBefore.revisionSum == 0) {
        return false;
      }
    }

    // Fast skip when cached row is valid, on the same axis, and neither beat
    // inputs, progress edge, final state, cache version, nor motion bundle
    // changed. Zero decoded_rr queries and zero writes.
    final bool beatFingerprintMatches =
        savedStamp != null &&
        savedStamp.identity == identity &&
        savedStamp.generation == fpBefore.generation &&
        savedStamp.revisionSum == fpBefore.revisionSum &&
        savedStamp.revisionMax == fpBefore.revisionMax;
    final bool motionMatches =
        savedStamp != null && savedStamp.motionStamp == motionStamp;
    final bool versionMatches =
        (savedAlgo == kAlgoVersion || (fullyPruned && savedAlgo != null)) &&
        savedCacheVersion == kStressCacheVersion;
    final bool progressMatches =
        targetThrough <= baseThrough && savedFinal == targetFinal;

    if (savedSlots != null &&
        !resetAxisFromScratch &&
        beatFingerprintMatches &&
        motionMatches &&
        versionMatches &&
        progressMatches) {
      return false;
    }

    // Start from preserved scores/motion when staying on the same axis.
    final List<int?> nextScores =
        (savedSlots != null && !resetAxisFromScratch)
            ? List<int?>.from(savedSlots.scores)
            : List<int?>.filled(slotCount, null);
    final List<bool?> nextMotion =
        (savedSlots != null && !resetAxisFromScratch)
            ? List<bool?>.from(savedSlots.motion)
            : List<bool?>.filled(slotCount, null);
    final Map<int, String> nextHourStamps =
        (savedSlots != null && !resetAxisFromScratch && savedStamp != null)
            ? Map<int, String>.from(savedStamp.hourStamps)
            : <int, String>{};

    var rescoredAnyBeatChunk = false;
    var sawAnyBeatInDay = false;

    // Score only hours that are new, unfinished, or whose padded input_rev
    // stamp changed. Skip hours completely behind prunedBefore when already
    // cached.
    final bool needBeatWork =
        edgeSec != null &&
        edgeSec > axisStart &&
        targetThrough > axisStart &&
        (savedSlots == null ||
            resetAxisFromScratch ||
            !beatFingerprintMatches ||
            !versionMatches ||
            targetThrough > baseThrough ||
            targetFinal != savedFinal);

    Map<int, int>? dayRevsBefore;
    if (needBeatWork) {
      dayRevsBefore = await LocalDb.rymeInputRevisions(
        axisStart - 3,
        axisEnd + 4,
      );
      final scorer = debugStressChunkScorer ?? scoreStressChunk;
      var cursor = axisStart;
      var hourIdx = 0;
      while (cursor < targetThrough) {
        if (ResetGate.changedSince(resetGen)) return false;
        final chunkEnd = math.min(cursor + _kHourSec, targetThrough);
        final chunkStamp = _chunkRevStamp(dayRevsBefore, cursor, chunkEnd);
        final prevChunkStamp = nextHourStamps[hourIdx];
        final isPrunedHour =
            prunedBefore != null && chunkEnd <= prunedBefore;
        final alreadyCovered =
            savedSlots != null &&
            !resetAxisFromScratch &&
            baseThrough >= chunkEnd;

        final shouldScoreChunk =
            chunkStamp.isNotEmpty &&
            !(isPrunedHour && alreadyCovered) &&
            (!alreadyCovered ||
                !versionMatches ||
                prevChunkStamp == null ||
                prevChunkStamp != chunkStamp);

        if (shouldScoreChunk) {
          final chunkRes = await scorer(
            dayStart: axisStart,
            chunkStart: cursor,
            chunkEnd: chunkEnd,
          );
          if (chunkRes.seenSlots.isNotEmpty) {
            sawAnyBeatInDay = true;
          }
          rescoredAnyBeatChunk = true;

          final firstSlot = (cursor - axisStart) ~/ kStressSlotSec;
          final lastSlotExcl =
              (chunkEnd - axisStart + kStressSlotSec - 1) ~/ kStressSlotSec;
          for (var s = firstSlot; s < lastSlotExcl && s < slotCount; s++) {
            final score = chunkRes.scores[s];
            if (score != null) {
              nextScores[s] = score;
            } else if (chunkRes.seenSlots.contains(s)) {
              // Retained beats existed for this slot, yet it is now unscorable
              // (e.g. mixed devices or bad beats) -> clear stale score.
              nextScores[s] = null;
            }
            // Otherwise no rows were found for slot `s` (beats pruned/gone):
            // preserve any previously stored score in `nextScores[s]`.
          }
        }
        nextHourStamps[hourIdx] = chunkStamp;
        cursor = chunkEnd;
        hourIdx++;
      }
    }

    // If this was a brand-new uncached day with zero beats seen across all
    // chunks (e.g. stale input_rev from pruned deletes with no remaining rows
    // and no motion), skip writing an empty row unless the day already had
    // retained 1Hz data / motion.
    if (savedSlots == null && !sawAnyBeatInDay && dayResultRow == null) {
      return false;
    }

    // Refresh motion flags independently of beat revisions whenever day_result
    // changed or on initial creation.
    if (!motionMatches || savedSlots == null || resetAxisFromScratch) {
      final payloadJson = dayResultRow?['payload_json'] as String?;
      if (payloadJson != null && payloadJson.isNotEmpty) {
        final extracted = await _extractMotionFlagsOffIsolate(
          payloadJson,
          start: axisStart,
          end: axisEnd,
        );
        if (extracted.isNotEmpty) {
          for (var s = 0; s < slotCount; s++) {
            final slotEnd = math.min(axisEnd, axisStart + (s + 1) * kStressSlotSec);
            final isPrunedSlot =
                prunedBefore != null && slotEnd <= prunedBefore;
            if (extracted.containsKey(s)) {
              nextMotion[s] = extracted[s];
            } else if (!isPrunedSlot) {
              nextMotion[s] = null;
            }
          }
        }
      }
    }

    if (ResetGate.changedSince(resetGen)) return false;

    // Optional test hook right before re-verifying stamps & committing.
    if (debugBeforeStressCommit != null) {
      await debugBeforeStressCommit!();
    }
    if (ResetGate.changedSince(resetGen)) return false;

    // Recheck input fingerprint & day_result before committing so a concurrent
    // write during isolate scoring triggers a retry rather than a stale commit.
    final fpAfter = await LocalDb.inputDayFingerprint(day);
    final dayResultAfter = await LocalDb.dayResult(day);
    final motionStampAfter = _motionStampOf(dayResultAfter);
    final identityAfter = await LocalDb.storeIdentity();
    if (identityAfter != identity) return false;
    if (fpAfter.generation != fpBefore.generation ||
        fpAfter.revisionSum != fpBefore.revisionSum ||
        fpAfter.revisionMax != fpBefore.revisionMax ||
        motionStampAfter != motionStamp) {
      prefetchedEdge = null;
      prefetchedPrunedBefore = null;
      continue;
    }

    // Preserve stored algo version when only pruned slots exist and nothing
    // was re-scored from retained beats.
    final int nextAlgo =
        rescoredAnyBeatChunk || savedAlgo == null ? kAlgoVersion : savedAlgo;
    final String nextSlotsJson = encodeStoredStressSlots(
      scores: nextScores,
      motion: nextMotion,
      version: kStressCacheVersion,
    );
    final String nextStampJson = _encodeInputStamp(
      identity: identity,
      generation: fpBefore.generation,
      revisionSum: fpBefore.revisionSum,
      revisionMax: fpBefore.revisionMax,
      motionStamp: motionStamp,
      hourStamps: nextHourStamps,
    );

    final bool contentChanged =
        existingRow == null ||
        savedStart != axisStart ||
        savedEnd != axisEnd ||
        savedThroughTs != targetThrough ||
        savedFinal != targetFinal ||
        savedAlgo != nextAlgo ||
        savedCacheVersion != kStressCacheVersion ||
        existingRow['slots'] != nextSlotsJson;

    final bool stampChanged = existingRow?['input_stamp'] != nextStampJson;
    if (!contentChanged && !stampChanged) {
      return false;
    }

    await LocalDb.putRymeStressDay(
      <String, Object?>{
        'day': day,
        'start_sec': axisStart,
        'end_sec': axisEnd,
        'slots': nextSlotsJson,
        'through_ts': targetThrough,
        'final': targetFinal ? 1 : 0,
        'algo': nextAlgo,
        'cache_version': kStressCacheVersion,
        'input_stamp': nextStampJson,
      },
      guard: guard,
    );
    return contentChanged;
  }

  return false;
}
