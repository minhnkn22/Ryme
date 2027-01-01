// Locked English copy and formatters for muscular load (Slice E6).
// UI slices (U5 Strength Summary & Strain composition panel, W Strain dial)
// use these constants and formatters verbatim without inventing new strings.

/// Absent placeholder shown whenever muscular load cannot be scored.
const kMuscularAbsent = '—';

/// Card heading and stat row title for muscular load.
const kMuscularLoadTitle = 'Muscular load';

/// Short provenance label marking muscular load as an estimate.
const kMuscularEstimateTag = 'Estimate';

/// Ryme Strain dial note when muscular load is blended into native Strain.
const kStrainIncludesMuscularNote = 'Incl. muscular';

/// Heading for the Strain composition panel (U5).
const kStrainCompositionTitle = 'Strain composition';

/// Row label for blended day strain in the composition panel.
const kStrainBlendedLabel = 'Blended day strain';

/// Row label for canonical cardio strain.
const kCardioStrainLabel = 'Cardio strain';

/// Provenance tag shown next to cardio strain.
const kCardioStrainSource = 'OpenStrap';

/// Row label for the muscular component in the Strain breakdown and dial stats.
const kMuscularComponentLabel = 'Muscular load';

/// Section heading for per-exercise load breakdown on the strength summary card.
const kMuscularByExerciseHeading = 'By exercise';

/// Method footnote for the Strength Summary muscular load card.
const kMuscularSummaryMethodNote =
    'Estimated from your logged sets using reps, load relative to your recent '
    '90-day 1RM estimate (or RPE when unloaded), proximity to failure, rest '
    'between sets and muscle-group size. Heart rate stays in cardio strain '
    'and is not counted twice.';

/// Explanation for the Strain dial and composition panel naming the design
/// anchor and the cardio-only rule for targets, trends, notifications and
/// exports.
const kStrainBlendExplanation =
    'Combines cardio strain and muscular load on the same nonlinear 0–21 '
    'scale before scoring. Design anchor: 20 hard compound sets (8 reps at '
    '75% of estimated 1RM, RPE 8) give 90 load points (≈ 8.8 strain on their '
    'own), capped at ≈ 14.2 strain from lifting alone. Your strain target, '
    'trends, notifications and exports use cardio strain only.';

/// Compact disclosure for Strain breakdowns where targets and exports remain
/// on cardio strain.
const kStrainTargetCardioOnlyNote =
    'Strain target, trends, notifications and exports keep the cardio value.';

/// Note shown when muscular load appears as a stat row only because another
/// Strain model, personal shift, or WHOOP export is active.
const kMuscularStatOnlyNote =
    'Shown alongside day strain without blending while another strain model '
    'or export is active.';

/// Empty-state note when a strength session has no logged sets.
const kMuscularNoSetsNote =
    'Log sets with weight or effort (RPE) to estimate muscular load.';

/// Abstention note when fewer than half of the session's sets can be scored.
const kMuscularTooFewScoredNote =
    'At least half of the logged sets need a weight with a recent 1RM '
    'estimate (≤ 10 reps) or an effort rating (RPE) to estimate muscular load.';

/// Partial-coverage note when at least half — but not all — sets were scored.
const kMuscularPartialCoverageNote =
    'Unscored sets are left out, so this figure covers only the scored sets.';

/// Partial-coverage note on the day Strain composition panel when some logged
/// sets or sessions could not be scored.
const kMuscularDayPartialCoverageNote =
    'Some logged sets or sessions could not be scored and are left out.';

/// Error state copy when muscular load cannot be read.
const kMuscularLoadFailedTitle = 'Could not estimate muscular load';
const kMuscularLoadFailedBody =
    'Your logged sets are still saved, but muscular load could not be read.';
const kMuscularRetryAction = 'Try again';

/// Headline for the Strength Summary muscular card:
/// `"Muscular load 54 · estimate"` or `"Muscular load — · estimate"`.
String muscularLoadHeadline(double? points) {
  final value = points == null || !points.isFinite
      ? kMuscularAbsent
      : '${points.round()}';
  return '$kMuscularLoadTitle $value · estimate';
}

/// Scored-sets ratio line: `"n of m sets scored"` (or `"1 of 1 set scored"`).
String muscularSetsScoredText(int scoredSets, int totalSets) =>
    '$scoredSets of $totalSets ${totalSets == 1 ? 'set' : 'sets'} scored';

/// Standalone strain equivalent line: `"≈ 6.3 strain on its own"`.
String muscularStrainAloneText(double strainAlone) =>
    '≈ ${strainAlone.toStringAsFixed(1)} strain on its own';

/// Cardio strain value cell: `"10.2 (OpenStrap)"` or `"—"`.
String cardioStrainValueText(num? cardioStrain) =>
    cardioStrain == null || !cardioStrain.isFinite
        ? kMuscularAbsent
        : '${cardioStrain.toDouble().toStringAsFixed(1)} ($kCardioStrainSource)';

/// Full cardio strain stat line: `"Cardio strain 10.2 (OpenStrap)"`.
String cardioStrainStatLine(num? cardioStrain) =>
    '$kCardioStrainLabel ${cardioStrainValueText(cardioStrain)}';

/// Muscular load delta value cell: `"+54"` or `"—"`.
String muscularLoadDeltaText(double? points) =>
    points == null || !points.isFinite
        ? kMuscularAbsent
        : '+${points.round()}';

/// Full muscular load stat line: `"Muscular load +54"`.
String muscularLoadStatLine(double? points) =>
    '$kMuscularComponentLabel ${muscularLoadDeltaText(points)}';

/// Blended day strain value formatted to one decimal place: `"12.4"` or `"—"`.
String blendedStrainValueText(num? strain) =>
    strain == null || !strain.isFinite
        ? kMuscularAbsent
        : strain.toDouble().toStringAsFixed(1);

/// Per-exercise load points formatted as whole points: `"27 pts"` / `"1 pt"`.
String muscularExercisePointsText(double points) {
  final rounded = points.round();
  return '$rounded ${rounded == 1 ? 'pt' : 'pts'}';
}
