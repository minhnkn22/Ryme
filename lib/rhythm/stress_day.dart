// Pure day-long stress domain models, slot math, workout/motion presentation
// masking, and cross-day sleep stress clipping.
//
// Raw historical scores (integer tenths 0..30 or null) and measured motion
// flags (nullable bool per slot) stay separate from effective view masks so
// session edits or deletions after raw pruning always re-mask cleanly.
import 'dart:convert';
import 'dart:math' as math;

import 'day.dart' show StressPoint;

/// Duration of one stress slot in seconds (5 minutes).
const int kStressSlotSec = 300;

/// View-only slot sentinel for a completed slot overlapping a done workout.
const int kStressSlotWorkout = -1;

/// View-only slot sentinel for a completed slot masked by high wrist movement.
const int kStressSlotMotion = -2;

/// Current JSON payload / cache schema version for `ryme_stress_day`.
const int kStressCacheVersion = 1;

/// Explicit heuristic cutoff on `activity_curve` five-minute wrist movement
/// fraction (`v` in 0..1): finite values `>= 0.6` exclude the slot as motion.
const double kStressMotionThreshold = 0.6;

/// Minimum observed fraction of a sleep window required to publish SleepStress.
const double kSleepStressMinCoverage = 0.70;

/// Effective day-long stress view for one local calendar day.
typedef StressDay = ({
  String day,
  int start,
  int end,
  int throughTs,
  List<int?> slots,
  bool isFinal,
  bool motionMasked,
  List<StressPoint> points,
  int lowMin,
  int mediumMin,
  int highMin,
  int excludedMin,
  int noReadingMin,
  List<({int start, int end})> excludedSpans,
});

/// Sleep-window stress summary clipped from one or more [StressDay] records.
typedef SleepStress = ({
  int start,
  int end,
  int lowSec,
  int mediumSec,
  int highSec,
  double coverage,
  double highPct,
  List<StressPoint> points,
});

/// Decoded stored payload of `ryme_stress_day.slots`.
typedef StoredStressSlots = ({
  int version,
  List<int?> scores,
  List<bool?> motion,
});

/// Number of 5-minute slots spanning `[start, end)` in epoch seconds.
///
/// Normal 24h day = 288, spring-forward 23h = 276, fall-back 25h = 300,
/// half-hour DST transitions = 282 / 294. Returns 0 for invalid bounds.
int stressSlotCount(int start, int end) {
  if (end <= start) return 0;
  final span = end - start;
  return (span + kStressSlotSec - 1) ~/ kStressSlotSec;
}

/// Exclusive completed slot boundary for `[start, end)` given band [edgeSec].
///
/// Never rounds a partial 5-minute slot upward: if `edgeSec` is inside a slot
/// (`slotStart <= edgeSec < slotEnd`), that slot remains unfinished until
/// `edgeSec >= slotEnd`.
int completedThroughTs({
  required int start,
  required int end,
  required int? edgeSec,
}) {
  if (end <= start) return start;
  if (edgeSec == null || edgeSec <= start) return start;
  if (edgeSec >= end) return end;
  final completedSlots = (edgeSec - start) ~/ kStressSlotSec;
  return start + completedSlots * kStressSlotSec;
}

/// Number of completed 5-minute slots within `[start, end)` at [throughTs].
int completedSlotCount({
  required int start,
  required int end,
  required int throughTs,
}) {
  if (end <= start) return 0;
  final clamped = throughTs.clamp(start, end);
  return (clamped - start) ~/ kStressSlotSec;
}

/// Encodes raw scores (tenths `0..30` or null) and nullable motion flags
/// (`0`, `1`, or `null`) into the versioned `ryme_stress_day.slots` JSON.
String encodeStoredStressSlots({
  required List<int?> scores,
  required List<bool?> motion,
  int version = kStressCacheVersion,
}) {
  assert(scores.length == motion.length);
  return jsonEncode(<String, Object?>{
    'v': version,
    'scores': [
      for (final s in scores)
        if (s == null || s < 0 || s > 30) null else s,
    ],
    'motion': [
      for (final m in motion)
        if (m == null) null else (m ? 1 : 0),
    ],
  });
}

/// Decodes `ryme_stress_day.slots` JSON and validates its length against
/// `[expectedSlots]`. Returns null on malformed, mismatched, or corrupt input.
StoredStressSlots? decodeStoredStressSlots(
  String rawJson, {
  required int expectedSlots,
}) {
  if (expectedSlots <= 0 || rawJson.isEmpty) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } catch (_) {
    return null;
  }
  if (decoded is! Map) return null;
  final rawScores = decoded['scores'];
  if (rawScores is! List || rawScores.length != expectedSlots) return null;

  final rawMotion = decoded['motion'];
  if (rawMotion != null &&
      (rawMotion is! List || rawMotion.length != expectedSlots)) {
    return null;
  }

  final rawVersion = decoded['v'];
  final version = rawVersion is int ? rawVersion : 1;

  final scores = List<int?>.filled(expectedSlots, null);
  for (var i = 0; i < expectedSlots; i++) {
    final item = rawScores[i];
    if (item == null) continue;
    if (item is! num || !item.isFinite) return null;
    final v = item.round();
    if (v < 0 || v > 30) return null;
    scores[i] = v;
  }

  final motion = List<bool?>.filled(expectedSlots, null);
  if (rawMotion is List) {
    for (var i = 0; i < expectedSlots; i++) {
      final item = rawMotion[i];
      if (item == null) continue;
      if (item is bool) {
        motion[i] = item;
      } else if (item is num && (item == 0 || item == 1)) {
        motion[i] = item == 1;
      } else {
        return null;
      }
    }
  }

  return (version: version, scores: scores, motion: motion);
}

/// Extracts per-slot motion flags from a decoded `activity_curve` list
/// (`[{'t': epochSec, 'v': fraction}, ...]`) aligned strictly to `[start, end)`
/// on the 5-minute slot grid.
///
/// Buckets that are out of range, misaligned (`(t - start) % 300 != 0`), or
/// carry non-finite/negative values are ignored so unknown motion stays null.
Map<int, bool> motionFlagsFromActivityCurve(
  Object? activityCurve, {
  required int start,
  required int end,
}) {
  if (activityCurve is! List || end <= start) return const {};
  final slotCount = stressSlotCount(start, end);
  final flags = <int, bool>{};
  for (final item in activityCurve) {
    if (item is! Map) continue;
    final t = item['t'];
    final v = item['v'];
    if (t is! int || v is! num || !v.isFinite || v < 0) continue;
    if (t < start || t >= end) continue;
    final offset = t - start;
    if (offset % kStressSlotSec != 0) continue;
    final slot = offset ~/ kStressSlotSec;
    if (slot < 0 || slot >= slotCount) continue;
    flags[slot] = v >= kStressMotionThreshold;
  }
  return flags;
}

/// Builds the read-time [StressDay] view from raw stored tenths, nullable
/// motion flags, and overlapping `status == 'done'` session windows.
///
/// Presentation masks (`-1` workout, `-2` motion) are applied here and never
/// mutate the stored raw scores. Only completed slots (`slotEnd <= throughTs`)
/// contribute to durations, points, and excluded spans; future slots stay null.
StressDay buildStressDay({
  required String day,
  required int start,
  required int end,
  required int throughTs,
  required List<int?> rawScores,
  required List<bool?> motionFlags,
  required bool isFinal,
  List<Map<String, Object?>> sessions = const [],
}) {
  final count = stressSlotCount(start, end);
  if (count <= 0 ||
      rawScores.length != count ||
      motionFlags.length != count) {
    throw ArgumentError(
      'Invalid StressDay dimensions for $day: '
      'bounds=[$start,$end) count=$count '
      'scores=${rawScores.length} motion=${motionFlags.length}',
    );
  }

  final clampedThrough = throughTs.clamp(start, end);
  final completed = completedSlotCount(
    start: start,
    end: end,
    throughTs: clampedThrough,
  );

  // Extract valid done session spans overlapping [start, end). Never retain
  // private flags, titles, or types on the resulting view model.
  final workoutSpans = <({int start, int end})>[];
  for (final s in sessions) {
    final status = s['status'];
    if (status != null && status != 'done') continue;
    final sStart = s['start_ts'];
    final sEnd = s['end_ts'];
    if (sStart is! num || sEnd is! num) continue;
    final lo = sStart.toInt();
    final hi = sEnd.toInt();
    if (hi <= lo) continue;
    if (lo < end && hi > start) {
      workoutSpans.add((start: lo, end: hi));
    }
  }

  final effectiveSlots = List<int?>.filled(count, null);
  final points = <StressPoint>[];
  final excludedSpans = <({int start, int end})>[];

  var lowMin = 0;
  var mediumMin = 0;
  var highMin = 0;
  var excludedMin = 0;
  var noReadingMin = 0;

  var anyMotionKnown = false;
  for (final m in motionFlags) {
    if (m != null) {
      anyMotionKnown = true;
      break;
    }
  }

  int? currentExcludedStart;
  int? currentExcludedEnd;

  void flushExcluded() {
    if (currentExcludedStart != null && currentExcludedEnd != null) {
      excludedSpans.add((start: currentExcludedStart!, end: currentExcludedEnd!));
      currentExcludedStart = null;
      currentExcludedEnd = null;
    }
  }

  for (var i = 0; i < completed; i++) {
    final slotStart = start + i * kStressSlotSec;
    final slotEnd = math.min(end, slotStart + kStressSlotSec);

    var overlapsWorkout = false;
    for (final span in workoutSpans) {
      if (span.start < slotEnd && span.end > slotStart) {
        overlapsWorkout = true;
        break;
      }
    }

    if (overlapsWorkout) {
      effectiveSlots[i] = kStressSlotWorkout;
      excludedMin += 5;
      currentExcludedStart ??= slotStart;
      currentExcludedEnd = slotEnd;
      continue;
    }

    if (motionFlags[i] == true) {
      effectiveSlots[i] = kStressSlotMotion;
      excludedMin += 5;
      currentExcludedStart ??= slotStart;
      currentExcludedEnd = slotEnd;
      continue;
    }

    flushExcluded();

    final raw = rawScores[i];
    if (raw == null || raw < 0 || raw > 30) {
      effectiveSlots[i] = null;
      noReadingMin += 5;
      continue;
    }

    effectiveSlots[i] = raw;
    if (raw < 10) {
      lowMin += 5;
    } else if (raw < 20) {
      mediumMin += 5;
    } else {
      highMin += 5;
    }
    points.add((at: slotStart, score: raw / 10.0));
  }

  flushExcluded();

  return (
    day: day,
    start: start,
    end: end,
    throughTs: clampedThrough,
    slots: List<int?>.unmodifiable(effectiveSlots),
    isFinal: isFinal,
    motionMasked: anyMotionKnown,
    points: List<StressPoint>.unmodifiable(points),
    lowMin: lowMin,
    mediumMin: mediumMin,
    highMin: highMin,
    excludedMin: excludedMin,
    noReadingMin: noReadingMin,
    excludedSpans: List<({int start, int end})>.unmodifiable(excludedSpans),
  );
}

/// Clips observed 5-minute stress slots across all [days] intersecting
/// `[fromTs, toTs)` (in epoch seconds) and returns the sleep stress summary.
///
/// Abstains (returns null) on invalid bounds or when observed seconds cover
/// less than 70% of the entire `[fromTs, toTs)` window. Never averages daily
/// percentages.
SleepStress? sleepStressOf(List<StressDay> days, int fromTs, int toTs) {
  if (toTs <= fromTs || days.isEmpty) return null;

  final segments = <({int start, int end, int tenths})>[];
  for (final d in days) {
    if (d.end <= fromTs || d.start >= toTs) continue;
    final completed = completedSlotCount(
      start: d.start,
      end: d.end,
      throughTs: d.throughTs,
    );
    final limit = math.min(completed, d.slots.length);
    for (var i = 0; i < limit; i++) {
      final val = d.slots[i];
      if (val == null || val < 0 || val > 30) continue;
      final slotStart = d.start + i * kStressSlotSec;
      final slotEnd = math.min(d.end, slotStart + kStressSlotSec);
      final ovStart = math.max(slotStart, fromTs);
      final ovEnd = math.min(slotEnd, toTs);
      if (ovEnd <= ovStart) continue;
      segments.add((start: ovStart, end: ovEnd, tenths: val));
    }
  }

  if (segments.isEmpty) return null;
  segments.sort((a, b) {
    final c = a.start.compareTo(b.start);
    return c != 0 ? c : a.end.compareTo(b.end);
  });

  var lowSec = 0;
  var mediumSec = 0;
  var highSec = 0;
  var cursor = fromTs;
  final points = <StressPoint>[];

  for (final seg in segments) {
    final start = math.max(seg.start, cursor);
    if (seg.end <= start) continue;
    final dur = seg.end - start;
    cursor = seg.end;
    if (seg.tenths < 10) {
      lowSec += dur;
    } else if (seg.tenths < 20) {
      mediumSec += dur;
    } else {
      highSec += dur;
    }
    points.add((at: start, score: seg.tenths / 10.0));
  }

  final windowSec = toTs - fromTs;
  final observedSec = lowSec + mediumSec + highSec;
  if (observedSec <= 0) return null;

  // Exact integer 70% check avoids IEEE 754 drift at exact 0.70 boundaries.
  if (observedSec * 100 < windowSec * 70) return null;

  final coverage = observedSec / windowSec;
  final highPct = highSec * 100.0 / observedSec;

  return (
    start: fromTs,
    end: toTs,
    lowSec: lowSec,
    mediumSec: mediumSec,
    highSec: highSec,
    coverage: coverage,
    highPct: highPct,
    points: List<StressPoint>.unmodifiable(points),
  );
}

/// Share of observed sleep stress seconds per band on 0–100.
({double lowPct, double mediumPct, double highPct}) sleepStressBandShares(
  SleepStress stress,
) {
  final total = stress.lowSec + stress.mediumSec + stress.highSec;
  if (total <= 0) {
    return (lowPct: 0.0, mediumPct: 0.0, highPct: 0.0);
  }
  return (
    lowPct: stress.lowSec * 100.0 / total,
    mediumPct: stress.mediumSec * 100.0 / total,
    highPct: stress.highSec * 100.0 / total,
  );
}
