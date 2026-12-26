// All stored-day reads go through the versioned DB seam. Day payloads are
// uncompressed, reduced and discarded in small batches off the main isolate.
import 'dart:isolate';
import '../data/db.dart';
import '../data/day_label.dart';
import '../ui2/activity/catalogue.dart' show activityLibrary, activityByName;
import 'band_model.dart';
import 'open_models.dart';

List<BandDay> _compact(List<Map<String, dynamic>> rows) {
  final out = <BandDay>[];
  for (final row in rows) {
    try {
      final d = BandDay.decode(row);
      if (d != null) out.add(d);
    } on FormatException {
      continue;
    } on TypeError {
      continue;
    }
  }
  return out;
}

Future<List<BandDay>> _decodeBatch(List<Map<String, dynamic>> batch) =>
    Isolate.run(() => _compact(batch));

/// Load only the requested interval + causal history. Include the following
/// onset to close a finished strain cycle, never to score the previous sleep.
Future<BandHistory> readBandHistory(
  String first,
  String last, {
  bool Function()? cancelled,
}) async {
  final from = dayLabelBefore(first, 30)!, through = dayLabelBefore(last, -1)!;
  final info = await LocalDb.withReadExecutor((db) async {
    final versions = await LocalDb.metricSeriesVersions(executor: db);
    final needs = await LocalDb.metricSeries(
      'sleep_need_min',
      from: from,
      measuredOnly: true,
      executor: db,
    );
    final keys = <String, ({String source, int version})>{};
    for (final v in versions) {
      final day = v['date'];
      if (day is! String ||
          day.compareTo(from) < 0 ||
          day.compareTo(through) > 0 ||
          v['source'] != 'band') {
        continue;
      }
      final devices = v['coverage_devices'] as String?;
      if (devices == null || devices.contains(',')) continue;
      final family = v['device_family'];
      if (family == null || v['algo_version'] is! int) continue;
      keys[day] = (
        source: '$family/$devices',
        version: v['algo_version'] as int,
      );
    }
    return (keys: keys, needs: {for (final n in needs) n['date']: n['value']});
  });
  final dates = info.keys.keys.toList();
  final result = <String, BandDay>{};
  for (int i = 0; i < dates.length; i += 8) {
    if (cancelled?.call() == true) return BandHistory({});
    final rows = await LocalDb.withReadExecutor((db) async {
      final batch = <Map<String, dynamic>>[];
      for (final key in dates.skip(i).take(8)) {
        final stamp = info.keys[key]!;
        final row = await LocalDb.dayResult(key, executor: db);
        if (row == null || row['algo_version'] != stamp.version) continue;
        batch.add({...row, 'sensorKey': stamp.source, 'need': info.needs[key]});
      }
      return batch;
    });
    for (final d in await _decodeBatch(rows)) {
      result[d.day] = d;
    }
  }
  List<Span>? strength;
  if (result.isNotEmpty) {
    try {
      final group = activityLibrary
          .firstWhere((g) => g.name == 'Strength')
          .items;
      final sessions = await LocalDb.withReadExecutor(
        (db) => LocalDb.sessionsInRange(
          localDayStartSec(from)!,
          localDayEndSec(through)!,
          executor: db,
        ),
      );
      strength = <Span>[];
      for (final row in sessions) {
        if (row['status'] != 'done' ||
            !const {
              'manual',
              'live',
              'detected',
              'band',
              'app',
            }.contains(row['source']) ||
            !group.contains(activityByName(row['type'] as String?))) {
          continue;
        }
        final start = row['start_ts'], end = row['end_ts'];
        if (start is int && end is int && start < end) {
          strength.add((start: start, end: end));
        }
      }
      strength.sort((a, b) => a.start.compareTo(b.start));
    } catch (_) {
      strength = null;
    }
  }
  return BandHistory(result, strength: strength);
}
