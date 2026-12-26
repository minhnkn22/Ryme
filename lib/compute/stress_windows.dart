// Five-minute orchestration of the same pinned RR cleaner, SI estimator
// and display mapping used for the overnight summary. No beat interpolation.
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'onehz_pipeline.dart' show stressScoreFromSi;

/// Score a single RR block. Require four minutes of actual time and at least
/// 200 clean beats. SI itself rejects narrow/quantised histograms.
double? stressBlock(List<double> rr, List<double> times) {
  if (rr.length < 200 ||
      rr.length != times.length ||
      times.last - times.first < 240000 ||
      times.last - times.first > 300000) {
    return null;
  }
  for (int i = 0; i < rr.length; i++) {
    if (!rr[i].isFinite ||
        !times[i].isFinite ||
        (i > 0 &&
            (times[i] < times[i - 1] || times[i] - times[i - 1] > 30000))) {
      return null;
    }
  }
  final clean = ana.correctRr(rr, rrTsMs: times);
  if (clean.nn.length < 200 || clean.nn.length < .8 * rr.length) return null;
  final si = ana.baevskyStressIndex(clean.nn, nnTimesMs: clean.nnTimesMs);
  final score = stressScoreFromSi(si.value?.si);
  return score == null ? null : double.parse((score * .03).toStringAsFixed(1));
}
