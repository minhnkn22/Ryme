// Locked English user-facing strings and formatters for Ryme Sleep Coach,
// the five-section Sleep breakdown, and Journal Impact cards.
//
// UI slices consume these constants and formatters verbatim. Keep wording
// plain and honest: use "Recovery" (never the internal score name), avoid
// statistical jargon outside the evidence sheet, and never imply causation.

/// Sleep Coach header, summary rows, and planner action.
const String sleepCoachTitle = 'Sleep Coach';
const String sleepNeedLabel = 'Sleep need';
const String sleepDebtLabel = 'Sleep debt';
const String recommendedBedtimeLabel = 'Recommended bedtime';
const String suggestedWakeLabel = 'Suggested wake';
const String suggestedWakeNote =
    'Suggested wake is an estimate from your sleep need and usual efficiency, '
    'separate from any scheduled alarm.';
const String openSleepPlannerAction = 'Open sleep planner';
const String sleepCoachUnavailable =
    'Sleep plan unavailable until more settled nights are recorded.';
const String sleepCoachStaleNotice =
    'Sleep plan is updating. Sync your band to refresh tonight’s targets.';
const String historicalPlanNote =
    'Tonight’s bedtime and wake targets apply only to today.';

/// Section 1: Sleep Stages card.
const String stagesHeading = 'Sleep stages';
const String typicalRangeLegend = 'Typical range';
const String durationLabel = 'Duration';
const String stageAwakeLabel = 'Awake';
const String stageLightLabel = 'Light';
const String stageDeepLabel = 'SWS (Deep)';
const String stageRemLabel = 'REM';
const String restorativeSleepLabel = 'Restorative sleep';
const String restorativeSleepSubtitle = 'Deep + REM';
const String stagesMissing = 'Sleep stages were not recorded for this night.';
const String stagesConfidenceNote =
    'Wrist sleep stages are an estimate; Deep sleep carries lower confidence.';
const String unknownSpansNote =
    'Unobserved intervals are shown as gaps, not assigned to a stage.';

/// Section 2: Hours vs. Needed card.
const String hoursVsNeededHeading = 'Hours vs. needed';
const String hoursOfSleepLabel = 'Hours of sleep';
const String sleepNeededLabel = 'Sleep needed';
const String healthyMinimumLabel = 'Healthy minimum';
const String recentStrainLabel = 'Recent strain';
const String appliedSleepDebtLabel = 'Sleep debt';
const String napCreditLabel = 'Nap credit';
const String sleepNeedMissing = 'No personal sleep need for this date yet.';
const String vs30DayAvgLabel = 'vs. 30-day avg.';
const String importedNeedFootnote =
    'Sleep need and breakdown from your WHOOP data.';

/// Section 3: Sleep Consistency card.
const String consistencyHeading = 'Sleep consistency';
const String optimalBedtimeLabel = 'Optimal bedtime';
const String optimalWaketimeLabel = 'Optimal wake time';
const String sriLabel = 'Sleep regularity index';
const String sriScaleNote =
    'Scored from -100 to 100 across adjacent nights '
    '(100 is identical timing).';
const String overlapApproximationLabel = '4-night schedule overlap';
const String overlapApproximationNote =
    'Approximation from four consecutive nights’ bed and wake overlap.';
const String importedConsistencyNote =
    'Sleep consistency from your WHOOP data.';
const String consistencyMissing =
    'Need four consecutive recorded nights to estimate consistency.';

/// Section 4: Sleep Efficiency card.
const String efficiencyHeading = 'Sleep efficiency';
const String asleepLabel = 'Asleep';
const String awakeTrackLabel = 'Awake';
const String wakeEventsLabel = 'Wake events';
const String inBedLabel = 'Time in bed';
const String efficiencyMissing =
    'Sleep efficiency was not recorded for this night.';

/// Section 5: Sleep Stress card.
const String sleepStressHeading = 'Sleep stress';
const String highStressLabel = 'High';
const String mediumStressLabel = 'Medium';
const String lowStressLabel = 'Low';
const String sleepStressMissing =
    'Sleep stress needs at least 70% beat coverage across the night.';
const String sleepStressNote =
    'Overnight stress curve (0.0–3.0) clipped to your sleep window.';

/// Weekly trends and range toggles.
const String weeklyTrendsHeading = 'Weekly trends';
const String avgLineLabel = 'Avg.';
const String rangeWeekLabel = 'W';
const String rangeMonthLabel = 'M';
const String rangeSixMonthsLabel = '6M';
const String optimalBandLabel = 'Optimal';
const String sufficientBandLabel = 'Sufficient';
const String poorBandLabel = 'Poor';

/// Journal Impact / Behavior Insights cards, evidence sheet, and empty/error states.
const String behaviorInsightsHeading = 'Behavior insights';
const String behaviorInsightsButton = 'Behavior insights';
const String journalImpactTitle = 'Journal impact';
const String tagsSectionHeading = 'Habits & tags';
const String dosesSectionHeading = 'Amounts & timing';
const String evidenceSheetTitle = 'How this was measured';
const String evidenceDisclaimer =
    'Association across your own measured days — never proof of cause.';
const String measuredOnlyNote =
    'Calculated from measured days only; imported vendor scores are excluded.';
const String fromWhoopHistory = 'From imported WHOOP history';
const String caffeineTimingCaveat =
    'Counts only your last caffeine of the day, so multiple drinks look the '
    'same by timing. A stressful day can bring both late caffeine and poor '
    'sleep.';
const String impactEmptyTitle = 'No clear patterns yet';
const String impactEmptyBody =
    'Keep logging your journal alongside measured nights. Patterns appear '
    'only when a behaviour separates clearly from day-to-day noise.';
const String impactErrorTitle = 'Could not load journal insights';
const String impactErrorBody =
    'Reading your saved journal insights failed. Your entries are safe.';
const String impactRetryAction = 'Try again';
const String noConfidenceNote =
    'Filtered for effect size and day-to-day spread; no adjusted q-value is '
    'reported for tag summaries.';
const String higherWithMoreLabel = 'Higher with more';
const String lowerWithMoreLabel = 'Lower with more';
const String higherWhenLaterLabel = 'Higher when later';
const String lowerWhenLaterLabel = 'Lower when later';
const String hourLaterUnit = 'hour later';
const String pointUnit = 'point';

/// All locked user-facing strings in this file, exposed so jargon-guard tests
/// can audit every constant directly.
const List<String> allSleepJournalCopyStrings = <String>[
  sleepCoachTitle,
  sleepNeedLabel,
  sleepDebtLabel,
  recommendedBedtimeLabel,
  suggestedWakeLabel,
  suggestedWakeNote,
  openSleepPlannerAction,
  sleepCoachUnavailable,
  sleepCoachStaleNotice,
  historicalPlanNote,
  stagesHeading,
  typicalRangeLegend,
  durationLabel,
  stageAwakeLabel,
  stageLightLabel,
  stageDeepLabel,
  stageRemLabel,
  restorativeSleepLabel,
  restorativeSleepSubtitle,
  stagesMissing,
  stagesConfidenceNote,
  unknownSpansNote,
  hoursVsNeededHeading,
  hoursOfSleepLabel,
  sleepNeededLabel,
  healthyMinimumLabel,
  recentStrainLabel,
  appliedSleepDebtLabel,
  napCreditLabel,
  sleepNeedMissing,
  vs30DayAvgLabel,
  importedNeedFootnote,
  consistencyHeading,
  optimalBedtimeLabel,
  optimalWaketimeLabel,
  sriLabel,
  sriScaleNote,
  overlapApproximationLabel,
  overlapApproximationNote,
  importedConsistencyNote,
  consistencyMissing,
  efficiencyHeading,
  asleepLabel,
  awakeTrackLabel,
  wakeEventsLabel,
  inBedLabel,
  efficiencyMissing,
  sleepStressHeading,
  highStressLabel,
  mediumStressLabel,
  lowStressLabel,
  sleepStressMissing,
  sleepStressNote,
  weeklyTrendsHeading,
  avgLineLabel,
  rangeWeekLabel,
  rangeMonthLabel,
  rangeSixMonthsLabel,
  optimalBandLabel,
  sufficientBandLabel,
  poorBandLabel,
  behaviorInsightsHeading,
  behaviorInsightsButton,
  journalImpactTitle,
  tagsSectionHeading,
  dosesSectionHeading,
  evidenceSheetTitle,
  evidenceDisclaimer,
  measuredOnlyNote,
  fromWhoopHistory,
  caffeineTimingCaveat,
  impactEmptyTitle,
  impactEmptyBody,
  impactErrorTitle,
  impactErrorBody,
  impactRetryAction,
  noConfidenceNote,
  higherWithMoreLabel,
  lowerWithMoreLabel,
  higherWhenLaterLabel,
  lowerWhenLaterLabel,
  hourLaterUnit,
  pointUnit,
];

/// Formats a duration in minutes as `H:MM`, preserving negative sign and
/// returning `—` when null or non-finite.
String formatSleepDuration(num? minutes) {
  if (minutes == null || !minutes.isFinite) return '—';
  final rounded = minutes.round();
  final sign = rounded < 0 ? '-' : '';
  final abs = rounded.abs();
  final h = abs ~/ 60;
  final m = (abs % 60).toString().padLeft(2, '0');
  return '$sign$h:$m';
}

/// Formats a signed duration adjustment (`+0:30`, `-0:20`, `0:00`), or `—`
/// when absent.
String formatSignedDuration(num? minutes) {
  if (minutes == null || !minutes.isFinite) return '—';
  final rounded = minutes.round();
  if (rounded == 0) return '0:00';
  final prefix = rounded > 0 ? '+' : '-';
  final abs = rounded.abs();
  final h = abs ~/ 60;
  final m = (abs % 60).toString().padLeft(2, '0');
  return '$prefix$h:$m';
}

/// Formats a percentage (0–100) as a whole number with `%`, or `—` when absent.
String formatSleepPercent(num? pct) {
  if (pct == null || !pct.isFinite) return '—';
  return '${pct.round()}%';
}

/// Formats a Phillips Sleep Regularity Index (-100..100), or `—` when absent.
String formatSri(num? sri) {
  if (sri == null || !sri.isFinite) return '—';
  return '${sri.round()}';
}

/// Formats a wake-events count, or `—` when absent.
String formatWakeEvents(int? count) => count == null ? '—' : '$count';

/// Formats the `+N more` overflow chip on Recovery Behavior Insights preview.
String formatImpactMoreCount(int count) => '+$count more';

/// Formats a Benjamini–Hochberg adjusted q-value for the evidence sheet.
/// Returns null when [q] is missing, non-finite, or outside [0, 1].
String? formatAdjustedQ(num? q) {
  if (q == null || !q.isFinite || q < 0 || q > 1) return null;
  final v = q.toDouble();
  if (v < 0.005) return 'Adjusted q < 0.01';
  return 'Adjusted q = ${v.toStringAsFixed(2)}';
}

/// Formats paired observation counts for an impact evidence line.
String? formatImpactCounts({int? nWith, int? nWithout, int? n}) {
  if (nWith != null && nWith > 0 && nWithout != null && nWithout > 0) {
    return '$nWith ${_dayWord(nWith)} with vs $nWithout without';
  }
  if (n != null && n > 0) {
    return '$n ${_dayWord(n)}';
  }
  return null;
}

String _dayWord(int n) => n == 1 ? 'day' : 'days';
