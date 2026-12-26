// Conservative personal residual fit. Uses independent local features only.
// Chronological train / selection / final evaluation. No refit after testing.
import 'dart:math' as math;
import '../data/day_label.dart';
import 'open_models.dart';

typedef Example = ({Trial pair, double? feature});

class CurveFit {
  final String through;
  final double center, intercept, slope, weight, featureCenter, limit;
  const CurveFit(
    this.through,
    this.center,
    this.intercept,
    this.slope,
    this.weight,
    this.featureCenter,
    this.limit,
  );
  double? apply(double x, double? feature) {
    if (finite(x, 0, limit) == null ||
        (weight != 0 && (feature == null || !feature.isFinite))) {
      return null;
    }
    final correction =
        intercept +
        slope * (x - center) +
        (weight == 0 ? 0 : weight * (feature! - featureCenter));
    return (x + correction.clamp(-limit * .15, limit * .15)).clamp(0.0, limit);
  }

  Map<String, dynamic> toJson() => {
    'through': through,
    'coefficients': [center, intercept, slope, weight, featureCenter],
  };
  static CurveFit? parse(dynamic raw, double limit) {
    if (raw is! Map ||
        raw['through'] is! String ||
        localDayStartSec(raw['through']) == null) {
      return null;
    }
    final v = raw['coefficients'];
    if (v is! List || v.length != 5 || v.any((x) => x is! num || !x.isFinite)) {
      return null;
    }
    final a = v.cast<num>().map((v) => v.toDouble()).toList();
    if (a[0] < 0 ||
        a[0] > limit ||
        a[1].abs() > limit * .15 ||
        a[2].abs() > .35 ||
        a[3].abs() > limit * .15 ||
        a[4].abs() > 2) {
      return null;
    }
    return CurveFit(raw['through'], a[0], a[1], a[2], a[3], a[4], limit);
  }
}

class ValidatedFit {
  final CurveFit fit;
  final Agreement before, after;
  final int trained, selected;
  const ValidatedFit(
    this.fit,
    this.before,
    this.after,
    this.trained,
    this.selected,
  );

  static ValidatedFit? learn(List<Example> examples, {required String metric}) {
    final limit = metric == 'strain' ? 21.0 : 100.0;
    final data =
        examples
            .where(
              (e) =>
                  finite(e.pair.prediction, 0, limit) != null &&
                  finite(e.pair.reference, 0, limit) != null &&
                  finite(
                        e.pair.base,
                        0,
                        metric == 'sleep' ? double.infinity : limit,
                      ) !=
                      null &&
                  localDayStartSec(e.pair.day) != null,
            )
            .toList()
          ..sort((a, b) => a.pair.day.compareTo(b.pair.day));
    if (data.length < 90 ||
        data.map((v) => v.pair.day).toSet().length != data.length) {
      return null;
    }
    final training = data.take(data.length - 45).toList();
    final validation = data.skip(training.length).take(15).toList();
    final test = data.skip(data.length - 30).toList();
    // Final 30 dates never enter model selection, centering, or regression.
    CurveFit? candidate(bool includeFeature) {
      final train = training
          .where((e) => !includeFeature || finite(e.feature, -2, 2) != null)
          .toList();
      if (train.length < 45) return null;
      final x0 = average(train.map((e) => e.pair.prediction));
      final y0 = includeFeature ? average(train.map((e) => e.feature!)) : 0.0;
      final correction = average(
        train.map((e) => e.pair.reference - e.pair.prediction),
      );
      if (correction.abs() > limit * .15) return null;
      // Ridge shrinkage toward the published curve. The optional second
      // feature is a normalized local signal, never an exported value.
      double xx = limit * limit * .04, yy = 3, xy = 0, xr = 0, yr = 0;
      for (final e in train) {
        final x = e.pair.prediction - x0,
            y = includeFeature ? e.feature! - y0 : 0.0;
        final r = e.pair.reference - e.pair.prediction - correction;
        xx += x * x;
        yy += y * y;
        xy += x * y;
        xr += x * r;
        yr += y * r;
      }
      final det = xx * yy - xy * xy;
      if (det <= 0) return null;
      final slope = ((xr * yy - yr * xy) / det).clamp(-.35, .35);
      final w = ((yr * xx - xr * xy) / det).clamp(-limit * .15, limit * .15);
      return CurveFit(data.last.pair.day, x0, correction, slope, w, y0, limit);
    }

    List<Trial>? evaluate(CurveFit curve, List<Example> set) {
      final out = <Trial>[];
      for (final e in set) {
        final y = curve.apply(e.pair.prediction, e.feature);
        if (y == null) return null;
        out.add((
          day: e.pair.day,
          prediction: y,
          reference: e.pair.reference,
          base: e.pair.base,
        ));
      }
      return out;
    }

    CurveFit? selected;
    double best = double.infinity;
    for (final enhanced in [false, true]) {
      final model = candidate(enhanced);
      if (model == null) continue;
      final preds = evaluate(model, validation);
      if (preds == null) continue;
      final error = Agreement.of(preds)!.mae;
      if (error < best) {
        best = error;
        selected = model;
      }
    }
    if (selected == null) return null;
    final finalPairs = evaluate(selected, test);
    if (finalPairs == null) return null;
    final before = Agreement.of(test.map((e) => e.pair))!;
    final current = Agreement.of(finalPairs, baseline: true)!;
    final after = Agreement.of(finalPairs)!;
    if (after.mae >= .90 * math.min(before.mae, current.mae) ||
        after.p90 > math.min(before.p90, current.p90) ||
        metric == 'recovery' &&
            (after.reversals != 0 ||
                after.colors < math.max(before.colors, current.colors))) {
      return null;
    }
    return ValidatedFit(
      selected,
      before,
      after,
      training.where((e) => selected!.weight == 0 || e.feature != null).length,
      validation.length,
    );
  }
}
