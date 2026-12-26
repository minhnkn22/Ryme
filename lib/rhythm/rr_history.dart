// A read-only view of retained beats. No new series is stored and no new
// version of an immutable day is written. Only read the full day on demand.
import 'dart:isolate';
import '../compute/stress_windows.dart';
import '../compute/substrate.dart' show monotonizeBeatAxis, plausibleRrOrNull;
import '../data/db.dart';
import '../data/day_label.dart';
import 'day.dart';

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
