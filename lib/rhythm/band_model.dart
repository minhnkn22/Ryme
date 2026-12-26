// Transient projection of saved measurements for the comparison screen.
// There is no access here to any WHOOP export or any network service.
import 'dart:convert';
import 'dart:typed_data';
import '../data/day_label.dart';
import '../data/series_codec.dart';
import 'open_models.dart';

class BandDay {
  final String day, source;
  final Span? night;
  final double? stress,
      asleep,
      efficiency,
      need,
      nap,
      hrv,
      weighted,
      rest,
      ceiling,
      recovery,
      strain;
  final Uint8List pulse;
  BandDay({
    required this.day,
    required this.source,
    required this.pulse,
    this.night,
    this.stress,
    this.asleep,
    this.efficiency,
    this.need,
    this.nap,
    this.hrv,
    this.weighted,
    this.rest,
    this.ceiling,
    this.recovery,
    this.strain,
  });

  static BandDay? decode(Map<String, dynamic> row) {
    if (row['partial'] == 1 || row['skipped'] == 1 || row['imported'] == 1) {
      return null;
    }
    final day = row['day_id'] as String;
    final start = localDayStartSec(day), end = localDayEndSec(day);
    final bundle = SeriesCodec.decodePayloadJson(row['payload_json']);
    if (start == null ||
        end == null ||
        bundle == null ||
        (bundle['date'] != null && bundle['date'] != day)) {
      return null;
    }
    if (bundle['import_snapshot'] == true) return null;
    if (bundle['source'] != null && bundle['source'] != 'band') return null;
    final sc = bundle['scalars'];
    if (sc is! Map) return null;
    final series = bundle['series'] as Map? ?? const {};
    Span? night;
    final raw = jsonDecode(row['window_json'] as String);
    if (raw is Map) {
      final w = raw['value'] is Map ? raw['value'] as Map : raw;
      final on = w['onset_ms'], off = w['offset_ms'];
      if (on is num && off is num && on.isFinite && off.isFinite) {
        final a = (on / 1000).round(), b = (off / 1000).round();
        if (a < b && b >= start && b < end && b - a <= 86400) {
          night = (start: a, end: b);
        }
      }
    }
    Iterable<Sample> samples(String k) sync* {
      for (final item in (series[k] as List? ?? const []).whereType<Map>()) {
        final t = item['t'], v = item['v'];
        if (t is int && v is num && v.isFinite) {
          yield (at: t, value: v.toDouble());
        }
      }
    }

    final pulse = Uint8List((end - start) ~/ 60);
    final seen = <int>{};
    for (final p in samples('hr_curve')) {
      if (p.at < start ||
          p.at >= end ||
          p.at % 60 != 0 ||
          p.value < 25 ||
          p.value > 240) {
        continue;
      }
      final i = (p.at - start) ~/ 60;
      pulse[i] = seen.add(i) ? p.value.round() : 0;
    }
    final stages = <Stage>[];
    for (final item
        in (series['hypnogram'] as List? ?? const []).whereType<Map>()) {
      if (item['start'] is int &&
          item['end'] is int &&
          item['stage'] is String) {
        stages.add((
          start: item['start'] as int,
          end: item['end'] as int,
          name: item['stage'] as String,
        ));
      }
    }
    final hrv = finite(sc['rmssd'], .1, 1000);
    return BandDay(
      day: day,
      source: row['sensorKey'] as String,
      night: night,
      pulse: pulse,
      stress: bundle['stress'] is Map
          ? finite(bundle['stress']['score'])
          : null,
      weighted: hrv == null
          ? null
          : weightedNight(night, stages, samples('hrv_timeline').toList()),
      asleep: finite(sc['tst_min'], 1, 1440),
      efficiency: finite(sc['efficiency']),
      need: finite(row['need'], 1, 1440),
      nap: finite(sc['nap_min'], 0, 720),
      hrv: hrv,
      rest: finite(sc['rhr'], 25, 130),
      ceiling: finite(sc['max_hr_used'], 80, 240),
      recovery: finite(sc['readiness']),
      strain: finite(sc['strain'], 0, 21),
    );
  }
}

class Projection {
  final String day;
  final double? sleep,
      recovery,
      weightedRecovery,
      consistency,
      target,
      weightedHrv;
  final NeedEstimate? alternateNeed;
  final Cardio? cycle;
  final int priorNights;
  final double? overnightStress, loggedStrength;
  double? feature(String metric) => switch (metric) {
    'recovery' =>
      weightedRecovery == null || recovery == null
          ? null
          : ((weightedRecovery! - recovery!) / 25).clamp(-2.0, 2.0),
    'sleep' => overnightStress == null ? null : overnightStress! / 100,
    'strain' =>
      loggedStrength == null ? null : (loggedStrength! / 60).clamp(0.0, 2.0),
    _ => null,
  };
  const Projection(
    this.day, {
    this.sleep,
    this.recovery,
    this.weightedRecovery,
    this.consistency,
    this.target,
    this.alternateNeed,
    this.cycle,
    this.priorNights = 0,
    this.weightedHrv,
    this.overnightStress,
    this.loggedStrength,
  });
  Map<String, double> get values => {
    'sleep': ?sleep,
    'recovery': ?recovery,
    'strain': ?cycle?.score,
  };
}

class BandHistory {
  final Map<String, BandDay> days;
  final List<Span>? strength;
  BandHistory(this.days, {this.strength});
  double? _strengthTime(BandDay d) {
    final start = d.night?.start, end = _at(d, -1)?.night?.start;
    if (strength == null || start == null || end == null || end <= start) {
      return null;
    }
    int last = start, seconds = 0;
    for (final item in strength!) {
      if (item.start >= end) break;
      if (item.end <= last) continue;
      final a = item.start > last ? item.start : last,
          b = item.end < end ? item.end : end;
      if (b > a) {
        seconds += b - a;
        last = b;
      }
    }
    return seconds / 60;
  }

  BandDay? _at(BandDay d, int back) {
    final n = days[dayLabelBefore(d.day, back)];
    return n?.source == d.source ? n : null;
  }

  Iterable<Sample> _samples(Span span, String source) sync* {
    var key = dayLabelOf(
      DateTime.fromMillisecondsSinceEpoch(span.start * 1000),
    );
    // A 48 hour interval can touch four local dates during a DST jump.
    for (int n = 0; n < 4; n++) {
      final start = localDayStartSec(key)!;
      if (start >= span.end) break;
      final d = days[key];
      if (d != null && d.source == source) {
        final first = ((span.start - start) ~/ 60).clamp(0, d.pulse.length);
        for (int i = first; i < d.pulse.length; i++) {
          final at = start + 60 * i;
          if (at >= span.end) break;
          if (d.pulse[i] > 0) yield (at: at, value: d.pulse[i].toDouble());
        }
      }
      key = dayLabelBefore(key, -1)!;
    }
  }

  Cardio? effort(String date, Span window) {
    final d = days[date];
    if (d == null ||
        d.ceiling == null ||
        window.end <= window.start ||
        window.end - window.start > 48 * 3600) {
      return null;
    }
    final rest = [
      for (int i = 1; i <= 28; i++) _at(d, i)?.rest,
    ].nonNulls.toList();
    if (rest.length != 28) return null;
    return openStrain(
      window,
      _samples(window, d.source),
      average(rest),
      d.ceiling,
    );
  }

  Cardio? _cycle(BandDay d) {
    final a = d.night?.start, b = _at(d, -1)?.night?.start;
    if (a == null || b == null || b - a < 8 * 3600 || b - a > 40 * 3600) {
      return null;
    }
    return effort(d.day, (start: a, end: b));
  }

  double? _regularity(BandDay d) =>
      scheduleOverlap([for (int i = 0; i < 4; i++) _at(d, i)?.night]);
  double? _sleep(BandDay d) =>
      openSleep(d.asleep, _at(d, 1)?.need, _regularity(d), d.efficiency);

  Projection? forDay(String day) {
    final d = days[day];
    if (d == null) return null;
    final yesterday = _at(d, 1);
    final history = [for (int i = 30; i > 0; i--) _at(d, i)];
    final prior = [for (final x in history) x?.hrv];
    final target = yesterday?.need;
    final c = _regularity(d);
    final sleep = openSleep(d.asleep, target, c, d.efficiency);
    final recovery = openRecovery(d.hrv, sleep, c, prior);
    final weighted = openRecovery(d.weighted, sleep, c, [
      for (final x in history) x?.weighted,
    ]);
    // An alternative need decomposition, scored separately so the comparison
    // can measure its effect. Use the upper quartile of prior sleep duration
    // as a local baseline, not the reference wearer's fitted intercept.
    final durations = history.skip(2).map((x) => x?.asleep).nonNulls.toList()
      ..sort();
    final alternative = yesterday == null || durations.length < 21
        ? null
        : openNeed(
            baseline: durations[(durations.length * .75).ceil() - 1],
            priorNeed: _at(d, 2)?.need,
            priorAsleep: yesterday.asleep,
            priorPerformance: _sleep(yesterday),
            strain: _cycle(yesterday)?.score,
            nap: yesterday.nap,
          );
    return Projection(
      day,
      sleep: sleep,
      recovery: recovery,
      weightedRecovery: weighted,
      consistency: c,
      target: target,
      alternateNeed: alternative,
      cycle: _cycle(d),
      priorNights: prior.nonNulls.length,
      weightedHrv: d.weighted,
      overnightStress: d.stress,
      loggedStrength: _strengthTime(d),
    );
  }
}
