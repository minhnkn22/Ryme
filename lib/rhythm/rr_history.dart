// A read-only view of retained beats and isolate-safe 5-minute slot scoring
// for the Ryme stress cache. Calls `stressBlock` unchanged.
import 'dart:isolate';

import '../compute/stress_windows.dart';
import '../compute/substrate.dart' show monotonizeBeatAxis, plausibleRrOrNull;
import '../data/day_label.dart';
import '../data/db.dart';
import 'day.dart';
import 'stress_day.dart' show kStressSlotSec;

/// Result of scoring one slot-grid-aligned chunk of `decoded_rr` rows.
///
/// [seenSlots] records every slot index that had at least one retained row
/// inside `[windowStart, windowEnd)`, even if the slot abstained (e.g. mixed
/// devices or corrupt beats). This lets the cache distinguish a pruned/empty
/// slot (preserve stored score) from a retained slot that is now unscorable
/// (clear stored score).
typedef StressChunkResult = ({
  Map<int, int> scores,
  Set<int> seenSlots,
});

/// Scores retained RR rows into 5-minute slot tenths (`0..30`) indexed by
/// elapsed 5-minute slot from [dayStart], filtering rows to
/// `[windowStart, windowEnd)` in epoch seconds using `beat_ts_ms ?? rr_ts_ms`.
///
/// Computes each beat's original slot index BEFORE monotonic timestamp repair
/// so repair can never shift a score into an adjacent slot.
StressChunkResult slotsForRows(
  List<Map<String, dynamic>> rows, {
  required int dayStart,
  required int windowStart,
  required int windowEnd,
}) {
  if (windowEnd <= windowStart || rows.isEmpty) {
    return (scores: const <int, int>{}, seenSlots: const <int>{});
  }
  final dayStartMs = dayStart * 1000;
  final windowStartMs = windowStart * 1000;
  final windowEndMs = windowEnd * 1000;
  final slotMs = kStressSlotSec * 1000;

  // Never splice intervals from two devices together. If two sensors overlap a
  // window, abstain for that slot until the source can be identified.
  final groups = <int, List<Map<String, dynamic>>>{};
  for (final row in rows) {
    final stamp = row['beat_ts_ms'] ?? row['rr_ts_ms'];
    if (stamp is! num ||
        !stamp.isFinite ||
        stamp < windowStartMs ||
        stamp >= windowEndMs ||
        stamp < dayStartMs) {
      continue;
    }
    final slot = (stamp - dayStartMs) ~/ slotMs;
    (groups[slot] ??= []).add(row);
  }

  final scores = <int, int>{};
  final seenSlots = <int>{};
  for (final entry in groups.entries) {
    final slot = entry.key;
    final group = entry.value;
    seenSlots.add(slot);
    if (group.length < 200 ||
        group.any((r) => r['device_id'] != group.first['device_id'])) {
      continue;
    }
    final rr = <double>[];
    final times = <double>[];
    for (final row in group) {
      final value = row['rr_ms'];
      if (value is! num) continue;
      final beat = plausibleRrOrNull(value);
      if (beat == null) continue;
      times.add(((row['beat_ts_ms'] ?? row['rr_ts_ms']) as num).toDouble());
      rr.add(beat);
    }
    monotonizeBeatAxis(times);
    final score = stressBlock(rr, times);
    if (score != null && score.isFinite) {
      scores[slot] = (score * 10).round().clamp(0, 30);
    }
  }
  return (scores: scores, seenSlots: seenSlots);
}

/// Reads one slot-grid-aligned chunk `[chunkStart, chunkEnd)` from `decoded_rr`
/// using the indexed `rec_ts` range query with ±3s padding, and scores
/// non-empty chunks on a worker isolate via [slotsForRows].
///
/// Never sends database handles or callbacks across the isolate boundary.
Future<StressChunkResult> scoreStressChunk({
  required int dayStart,
  required int chunkStart,
  required int chunkEnd,
}) async {
  if (chunkEnd <= chunkStart) {
    return (scores: const <int, int>{}, seenSlots: const <int>{});
  }
  final rows = await LocalDb.decodedRrByRecTsRange(
    fromRecTs: chunkStart - 3,
    toRecTs: chunkEnd + 3,
  );
  if (rows.isEmpty) {
    return (scores: const <int, int>{}, seenSlots: const <int>{});
  }
  final sendable = <Map<String, dynamic>>[
    for (final r in rows)
      <String, dynamic>{
        'device_id': r['device_id'],
        'beat_ts_ms': r['beat_ts_ms'],
        'rr_ts_ms': r['rr_ts_ms'],
        'rr_ms': r['rr_ms'],
      },
  ];
  return Isolate.run(
    () => slotsForRows(
      sendable,
      dayStart: dayStart,
      windowStart: chunkStart,
      windowEnd: chunkEnd,
    ),
  );
}

List<StressPoint> pointsForRows(
  List<Map<String, dynamic>> rows,
  int start,
  int end,
) {
  // Never splice intervals from two devices together. If two sensors
  // overlap a window, abstain until the source can be identified.
  final groups = <int, List<Map<String, dynamic>>>{};
  for (final row in rows) {
    final stamp = row['beat_ts_ms'] ?? row['rr_ts_ms'];
    if (stamp is! num ||
        !stamp.isFinite ||
        stamp < start * 1000 ||
        stamp >= end * 1000) {
      continue;
    }
    final slot = (stamp - start * 1000) ~/ 300000;
    (groups[slot] ??= []).add(row);
  }
  final result = <StressPoint>[];
  for (final group in groups.values) {
    if (group.length < 200 ||
        group.any((r) => r['device_id'] != group.first['device_id'])) {
      continue;
    }
    final rr = <double>[], times = <double>[];
    for (final row in group) {
      final value = row['rr_ms'];
      if (value is! num) continue;
      final beat = plausibleRrOrNull(value);
      if (beat == null) continue;
      times.add(((row['beat_ts_ms'] ?? row['rr_ts_ms']) as num).toDouble());
      rr.add(beat);
    }
    monotonizeBeatAxis(times);
    final score = stressBlock(rr, times);
    if (score != null) {
      result.add((at: (times.last / 1000).floor(), score: score));
    }
  }
  return result..sort((a, b) => a.at.compareTo(b.at));
}

Future<List<StressPoint>> readStressHistory(
  String day, {
  int? latest,
  bool Function()? cancelled,
}) async {
  final start = localDayStartSec(day), end = localDayEndSec(day);
  if (start == null || end == null) return const [];
  int cursor = start;
  if (latest != null) {
    if (latest < start || latest >= end) return const [];
    // The last block could be a partial one. Include the one before it.
    cursor = (start + ((latest - start) ~/ 300 - 1) * 300).clamp(start, end);
  }
  final stop = latest == null ? end : latest + 1;
  final result = <StressPoint>[];
  // Hourly reads bound SQLite result and isolate message sizes.
  while (cursor < stop && cancelled?.call() != true) {
    final to = (cursor + 3600).clamp(cursor, stop);
    final rows = await LocalDb.decodedRrByRecTsRange(
      fromRecTs: cursor - 3,
      toRecTs: to + 3,
    );
    final from = cursor;
    if (rows.isNotEmpty) {
      result.addAll(await Isolate.run(() => pointsForRows(rows, from, to)));
    }
    cursor = to;
  }
  return result;
}
