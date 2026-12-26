// Read-only comparison models. Never persisted as OpenStrap measurements.
// Adapted from majcheradam/whoop-formulas (MIT). See NOTICE.md.
import 'dart:math' as math;

double? finite(Object? v, [double min = 0, double max = 100]) =>
    v is num && v.isFinite && v >= min && v <= max ? v.toDouble() : null;

double average(Iterable<double> x) => x.reduce((a, b) => a + b) / x.length;
double median(Iterable<double> x) {
  final a = x.toList()..sort();
  return (a[(a.length - 1) ~/ 2] + a[a.length ~/ 2]) / 2;
}

double? openSleep(num? asleep, num? need, num? consistency, num? efficiency) {
  final a = finite(asleep, 1, 1440),
      n = finite(need, 1, 1440),
      c = finite(consistency),
      e = finite(efficiency);
  if (a == null || n == null || c == null || c == 0 || e == null) return null;
  final share = math.min(1.0, a / n);
  return (70.963977 / (1 + math.exp(-8.351301 * (share - .448588))) +
          .191134 * c +
          .373415 * e -
          33.75389)
      .clamp(0.0, 100.0);
}

/// Always supply exactly the preceding 30 observations from the same method.
double? openRecovery(
  num? hrv,
  num? sleep,
  num? consistency,
  List<num?> previous,
) {
  final h = finite(hrv, .1, 1000), s = finite(sleep), c = finite(consistency);
  if (h == null || s == null || c == null || c == 0 || previous.length != 30) {
    return null;
  }
  final logs = <double>[];
  for (final value in previous) {
    final v = finite(value, .1, 1000);
    if (v == null) return null;
    logs.add(math.log(v));
  }
  final mean = average(logs);
  final sd = math.max(
    .001,
    math.sqrt(logs.fold<double>(0, (a, x) => a + (x - mean) * (x - mean)) / 29),
  );
  final a = math.log(h) - median(logs.skip(23)), b = math.log(h) - median(logs);
  final p = (s - 75) / 10;
  final z =
      .630701 +
      2.959245 * a +
      5.13287 * a * a +
      3.871758 * b * b +
      .512569 * b / sd -
      1.217057 * math.max(0, b - a) -
      .62106 * math.log(sd / .15) +
      .196624 * p +
      .197666 * math.min(p + 1, 0) -
      .119744 * (c - 60) / 20;
  return 100 / (1 + math.exp(-z));
}

/// Candidate debt from whoop-formulas and strain bonus from wearable5.0.
/// Baseline must be learned from this wearer's past nights. Never use another
/// wearer's published resting requirement. No nap estimate means no result.
typedef NeedEstimate = ({
  double minutes,
  double debt,
  double strainBonus,
  double nap,
});
NeedEstimate? openNeed({
  required num? baseline,
  required num? priorNeed,
  required num? priorAsleep,
  required num? priorPerformance,
  required num? strain,
  required num? nap,
}) {
  final b = finite(baseline, 180, 900),
      n = finite(priorNeed, 1, 1440),
      a = finite(priorAsleep, 1, 1440),
      p = finite(priorPerformance),
      d = finite(strain, 0, 21),
      credit = finite(nap, 0, 720);
  if (b == null ||
      n == null ||
      a == null ||
      p == null ||
      d == null ||
      credit == null) {
    return null;
  }
  final debt = ((n - a) * (p > 74 ? 9 / 14 : .5)).floorToDouble().clamp(
    0.0,
    127.8,
  );
  final bonus = 102 / (1 + math.exp((17 - d) / 3.5));
  final m = b + debt + bonus - credit;
  if (m <= 0 || m > 1440) return null;
  return (minutes: m, debt: debt, strainBonus: bonus, nap: credit);
}

typedef Span = ({int start, int end});
typedef Stage = ({int start, int end, String name});
typedef Sample = ({int at, double value});
typedef Cardio = ({double score, double coverage, List<double> minutes});

/// Compare four main sleep intervals aligned to the local wake date. Mean
/// intersection over union is an explicit approximation of consistency.
double? scheduleOverlap(List<Span?> windows) {
  if (windows.length != 4 || windows.contains(null)) return null;
  final spans = <Span>[];
  for (final w in windows.nonNulls) {
    if (w.end <= w.start || w.end - w.start > 86400) return null;
    final a = DateTime.fromMillisecondsSinceEpoch(w.start * 1000);
    final b = DateTime.fromMillisecondsSinceEpoch(w.end * 1000);
    final offset = a.day == b.day && a.month == b.month && a.year == b.year
        ? 0
        : 1440;
    final x = a.hour * 60 + a.minute - offset, y = b.hour * 60 + b.minute;
    if (y <= x) return null;
    spans.add((start: x, end: y));
  }
  double sum = 0;
  for (int i = 0; i < 4; i++) {
    for (int j = 0; j < i; j++) {
      final a = spans[i], b = spans[j];
      final overlap = math.min(a.end, b.end) - math.max(a.start, b.start);
      sum +=
          math.max(0, overlap) /
          (math.max(a.end, b.end) - math.min(a.start, b.start));
    }
  }
  return 100 * sum / 6;
}

/// Use the midpoint of each existing 5-minute cleaned RMSSD window. A
/// gradual time weight (1 to 1.5) and a deep-sleep multiplier (1.5) are
/// hypotheses evaluated separately, never official or measured HRV.
double? weightedNight(Span? night, List<Stage> stages, List<Sample> rolling) {
  if (night == null || night.end - night.start < 3600 || stages.isEmpty) {
    return null;
  }
  int cursor = 0, prior = 0, asleep = 0;
  for (final s in stages) {
    if (s.start < prior || s.end <= s.start) return null;
    prior = s.end;
    if (const {'deep', 'light', 'rem'}.contains(s.name)) {
      asleep += math.max(
        0,
        math.min(night.end, s.end) - math.max(night.start, s.start),
      );
    }
  }
  if (asleep < 3600) return null;
  double total = 0, weight = 0;
  final bins = <int>{};
  int last = 0;
  for (final sample in rolling) {
    if (sample.at < last) return null;
    last = sample.at;
    final t = sample.at - 150;
    if (t < night.start + 150 ||
        sample.at > night.end ||
        finite(sample.value, .1, 1000) == null) {
      continue;
    }
    while (cursor < stages.length && stages[cursor].end <= t) {
      cursor++;
    }
    if (cursor == stages.length) break;
    final s = stages[cursor];
    if (t < s.start ||
        !const {'deep', 'light', 'rem'}.contains(s.name) ||
        !bins.add(t ~/ 60)) {
      continue;
    }
    final w =
        (1 + .5 * (t - night.start) / (night.end - night.start)) *
        (s.name == 'deep' ? 1.5 : 1);
    total += w * sample.value;
    weight += w;
  }
  return bins.length * 60 < asleep * .65 || weight == 0 ? null : total / weight;
}

/// Integrate actual observed minute bins over a half-open interval. Never
/// stretch a sample across a missing minute. Time is absolute, including DST.
Cardio? openStrain(
  Span window,
  Iterable<Sample> minutes,
  num? resting,
  num? maxHr,
) {
  final rest = finite(resting, 25, 130), ceiling = finite(maxHr, 80, 240);
  final length = window.end - window.start;
  if (rest == null ||
      ceiling == null ||
      rest >= ceiling ||
      length < 60 ||
      length > 48 * 3600) {
    return null;
  }
  var last = window.start, covered = 0;
  double load = 0;
  final zones = List.filled(6, 0.0);
  final maxGap = math.min(900, math.max(60, length ~/ 20));
  for (final sample in minutes) {
    if (sample.at >= window.end) break;
    if (sample.at + 60 <= window.start ||
        finite(sample.value, 25, 240) == null) {
      continue;
    }
    final lo = math.max(window.start, sample.at),
        hi = math.min(window.end, sample.at + 60);
    if (lo < last || lo - last > maxGap) return null;
    final seconds = hi - lo;
    final reserve = ((sample.value - rest) / (ceiling - rest)).clamp(-.29, 1.1);
    final gate =
        1 / (1 + math.exp(-((reserve - .31265) / .015).clamp(-50.0, 50.0)));
    load += seconds / 60 * math.exp(5.991151 * (reserve - .5)) * gate;
    zones[const [.4, .6, .7, .8, .9].where((v) => reserve >= v).length] +=
        seconds / 60;
    covered += seconds;
    last = hi;
  }
  if (covered < .95 * length || window.end - last > maxGap) return null;
  return (
    score: (3.756623 + 8.531223 * math.log(1 + .010644 * load)).clamp(
      0.0,
      21.0,
    ),
    coverage: covered / length,
    minutes: zones,
  );
}

/// Compare candidate outputs before rounding. Scores and dates persist only
/// in memory while the report is open.
typedef Trial = ({
  String day,
  double reference,
  double prediction,
  double? base,
});
int recoveryBand(double x) => x.round() <= 33
    ? 0
    : x.round() <= 66
    ? 1
    : 2;

class Agreement {
  final int count, matches, colors, reversals;
  final double mae, bias, p90;
  const Agreement(
    this.count,
    this.matches,
    this.colors,
    this.reversals,
    this.mae,
    this.bias,
    this.p90,
  );
  static Agreement? of(
    Iterable<Trial> pairs, {
    int digits = 0,
    bool baseline = false,
  }) {
    final errors = <double>[];
    int matches = 0, colors = 0, reversals = 0;
    for (final p in pairs) {
      final x = baseline ? p.base : p.prediction;
      if (x == null || !x.isFinite || !p.reference.isFinite) continue;
      final d = (recoveryBand(x) - recoveryBand(p.reference)).abs();
      if (d == 0) colors++;
      if (d == 2) reversals++;
      if (x.toStringAsFixed(digits) == p.reference.toStringAsFixed(digits)) {
        matches++;
      }
      errors.add(x - p.reference);
    }
    if (errors.isEmpty) return null;
    final abs = errors.map((e) => e.abs()).toList()..sort();
    return Agreement(
      abs.length,
      matches,
      colors,
      reversals,
      average(abs),
      average(errors),
      abs[(abs.length * .9).ceil() - 1],
    );
  }
}
