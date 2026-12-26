// A formula check (export features) and an end-to-end check (local inputs)
// answer different questions. Only the latter may propose personalization.
import '../data/day_label.dart';
import '../ui2/sleep_ring_model.dart';
import 'open_models.dart';
import 'score_fit.dart';
import 'band_model.dart';

typedef ActivityLabel = ({int start, int end, double strain});

enum Check {
  simple('Time asleep ÷ need'),
  sleepFormula('Sleep formula'),
  officialSleep('Recovery with official sleep', recovery: true),
  modeledSleep('Recovery with estimated sleep', recovery: true),
  localSleep('Sleep Performance'),
  localRecovery('Recovery', recovery: true),
  localStrain('Cycle Strain', digits: 1),
  adjustedHrv('Stage-weighted HRV', unit: 'ms', digits: 1),
  weighted('Recovery with weighted HRV', recovery: true),
  regularity('Sleep consistency'),
  priorNeed('Prior evening’s sleep need', unit: 'min'),
  otherNeed('Alternative sleep need', unit: 'min'),
  debt('Estimated sleep debt', unit: 'min'),
  aligned('Strain over export cycle', digits: 1),
  activity('Workout Strain', digits: 1);

  final String label, unit;
  final int digits;
  final bool recovery;
  const Check(
    this.label, {
    this.unit = 'pts',
    this.digits = 0,
    this.recovery = false,
  });
}

class LabReport {
  final Map<Check, List<Trial>> rows;
  final Map<String, ValidatedFit> fits;
  final Map<String, int> eligible;
  final int days, overlap, skipped;
  final bool bandUnavailable;
  const LabReport(
    this.rows,
    this.fits,
    this.eligible,
    this.days,
    this.overlap,
    this.skipped, {
    this.bandUnavailable = false,
  });

  /// Only aggregate errors from named checks can appear here. Never include
  /// input rows, timestamps, model parameters or imported labels.
  String? get summary {
    final lines = <String>[];
    for (final k in Check.values) {
      final trials = rows[k];
      if (trials == null || trials.length < 5) continue;
      final stats = Agreement.of(trials, digits: k.digits);
      if (stats == null || stats.count < 5) continue;
      final category = switch (k) {
        Check.localSleep || Check.localRecovery || Check.localStrain => 'Band',
        Check.simple ||
        Check.sleepFormula ||
        Check.officialSleep ||
        Check.modeledSleep => 'Export',
        _ => 'Diagnostic',
      };
      String fmt(double n) => n.toStringAsFixed(k.digits + 1);
      final values = [
        '$category / ${k.label} (${k.unit})',
        '${stats.count} pairs',
        'MAE ${fmt(stats.mae)}',
        'bias ${fmt(stats.bias)}',
        'P90 ${fmt(stats.p90)}',
        '${stats.matches} exact',
        if (k.recovery) '${stats.colors} same color',
        if (k.recovery) '${stats.reversals} red/green flips',
      ];
      final common = trials.where((p) => p.base != null).toList();
      if (category == 'Band' && common.length >= 5) {
        final current = Agreement.of(common, baseline: true);
        final candidate = Agreement.of(common);
        if (current != null && candidate != null && current.count >= 5) {
          values.add(
            'original vs open MAE on ${current.count} shared pairs '
            '${fmt(current.mae)} vs ${fmt(candidate.mae)}',
          );
        }
      }
      lines.add(values.join(' · '));
    }
    if (lines.isEmpty) return null;
    return [
      'Rhythm score comparison · all eligible pairs · minimum 5 per row',
      'Only Band rows test independent predictions. No personal corrections applied.',
      ...lines,
    ].join('\n\n');
  }

  static LabReport evaluate(
    Map<String, Map<String, dynamic>> exports,
    BandHistory history,
    List<ActivityLabel> activities,
    String cutoff, {
    bool unavailable = false,
  }) {
    final days =
        exports.keys
            .where(
              (k) => localDayStartSec(k) != null && k.compareTo(cutoff) < 0,
            )
            .toList()
          ..sort();
    final checks = <Check, List<Trial>>{};
    final fitData = <String, List<Example>>{};
    int overlap = 0, skipped = 0;
    final earliest = days.length <= 180 ? 0 : days.length - 180;
    final boundary = localDayStartSec(cutoff)!;
    void add(
      Check k,
      String day,
      double? x,
      double? y, {
      double? base,
      String? fit,
      double? feature,
    }) {
      if (x == null || y == null || !x.isFinite || !y.isFinite) return;
      final t = (day: day, reference: y, prediction: x, base: base);
      (checks[k] ??= []).add(t);
      if (fit != null && base != null) {
        (fitData[fit] ??= []).add((pair: t, feature: feature));
      }
    }

    final vendorHrv = <double?>[];
    for (final (i, day) in days.indexed) {
      final ref = exports[day]!;
      if (ref['ambiguous'] == true) {
        skipped++;
        vendorHrv.add(null);
        continue;
      }
      final hr = finite(ref['rmssd'], .1, 1000),
          s = finite(ref['performancePct']),
          r = finite(ref['recovery']),
          efficiency = finite(ref['effPct']),
          consistency = finite(ref['consistencyPct']),
          need = finite(ref['needMin'], 1, 1440),
          minutes = finite(ref['asleepMin'], 1, 1440),
          strain = finite(ref['strain'], 0, 21);
      final est = openSleep(minutes, need, consistency, efficiency);
      if (est != null && s != null) {
        add(Check.simple, day, 100 * (minutes! / need!).clamp(0.0, 1.0), s);
        add(Check.sleepFormula, day, est, s);
        if (i >= 30) {
          final prior = vendorHrv.sublist(i - 30);
          add(
            Check.officialSleep,
            day,
            openRecovery(hr, s, consistency, prior),
            r,
          );
          add(
            Check.modeledSleep,
            day,
            openRecovery(hr, est, consistency, prior),
            r,
          );
        }
      }
      vendorHrv.add(hr);
      if (i < earliest) continue;
      final band = history.days[day];
      if (band == null) continue;
      // Guard against a different night being filed under the same date.
      final wake = ref['sleepWake'];
      if (wake is int &&
          band.night != null &&
          (wake - band.night!.end).abs() > 4 * 3600) {
        skipped++;
        continue;
      }
      overlap++;
      final p = history.forDay(day)!;
      // The standard dial can exceed 100% when sleep exceeds need. Only
      // the sweep is capped. Preserve that distinction in head-to-head tests.
      final originalSleep = band.asleep != null && band.need != null
          ? sleepRingModel(
              durationMin: band.asleep!,
              needMin: band.need!,
            ).pct.toDouble()
          : null;
      add(
        Check.localSleep,
        day,
        p.sleep,
        s,
        base: originalSleep,
        fit: 'sleep',
        feature: p.feature('sleep'),
      );
      add(
        Check.localRecovery,
        day,
        p.recovery,
        r,
        base: band.recovery,
        fit: 'recovery',
        feature: p.feature('recovery'),
      );
      add(
        Check.localStrain,
        day,
        p.cycle?.score,
        strain,
        base: band.strain,
        fit: 'strain',
        feature: p.feature('strain'),
      );
      add(Check.adjustedHrv, day, p.weightedHrv, hr, base: band.hrv);
      add(Check.weighted, day, p.weightedRecovery, r, base: p.recovery);
      add(Check.regularity, day, p.consistency, consistency);
      add(Check.priorNeed, day, p.target, need, base: band.need);
      add(Check.otherNeed, day, p.alternateNeed?.minutes, need, base: p.target);
      add(
        Check.debt,
        day,
        p.alternateNeed?.debt,
        finite(ref['debtMin'], 0, 1440),
      );
      final a = ref['cycle start time'], b = ref['cycle end time'];
      if (a is int &&
          b is int &&
          b <= boundary &&
          b - a >= 8 * 3600 &&
          strain != null) {
        add(
          Check.aligned,
          day,
          history.effort(day, (start: a, end: b))?.score,
          strain,
          base: p.cycle?.score,
        );
      }
    }
    final ids = <(int, int), int>{};
    for (final w in activities) {
      ids.update((w.start, w.end), (n) => n + 1, ifAbsent: () => 1);
    }
    for (final w in activities) {
      if (w.end > boundary || ids[(w.start, w.end)] != 1) continue;
      final dt = DateTime.fromMillisecondsSinceEpoch(w.start * 1000);
      final date = dayLabelOf(dt);
      final label =
          '$date ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
      add(
        Check.activity,
        label,
        history.effort(date, (start: w.start, end: w.end))?.score,
        finite(w.strain, 0, 21),
      );
    }
    final fits = <String, ValidatedFit>{};
    for (final entry in fitData.entries) {
      final fit = ValidatedFit.learn(entry.value, metric: entry.key);
      if (fit != null) fits[entry.key] = fit;
    }
    return LabReport(
      checks,
      fits,
      {for (final e in fitData.entries) e.key: e.value.length},
      days.length,
      overlap,
      skipped,
      bandUnavailable: unavailable,
    );
  }
}
