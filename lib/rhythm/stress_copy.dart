// Locked English user-facing strings and formatters for Ryme Stress Monitor
// (U3), Sleep Stress coverage (U4), and the Health tab Stress preview card.
//
// UI slices consume these constants and formatters verbatim. Keep wording
// plain and honest: no technical/statistical jargon, and never show zero high
// stress when no observed windows exist.

// ── Screen chrome & info sheet ────────────────────────────────────────────────
const String stressMonitorTitle = 'STRESS MONITOR';
const String stressInfoTooltip = 'How stress is estimated';
const String stressInfoTitle = 'Physiological stress';
const String stressInfoBody =
    'Ryme estimates physiological stress from five-minute heart-beat timing '
    'patterns on a 0.0–3.0 scale. Logged workouts and high-movement intervals '
    'are excluded so exercise is not counted as stress. Gaps are left blank. '
    'This is a local estimate and cannot identify your mood or reproduce '
    'WHOOP’s proprietary score.';
const String stressDoneAction = 'Done';
const String stressPreviousDayTooltip = 'Previous day';
const String stressNextDayTooltip = 'Next day';
const String stressTodayLabel = 'Today';

// ── Gauge, bands, and trace inspection ────────────────────────────────────────
const String stressScaleMin = '0.0';
const String stressScaleMax = '3.0';
const String stressNoReadingUpper = 'NO READING';
const String stressBandLow = 'Low';
const String stressBandMedium = 'Medium';
const String stressBandHigh = 'High';
const String stressWaitingForBeats = 'Waiting for beat intervals';
const String stressLiveEstimate = 'Live estimate';
const String stressLastRecorded = 'Last recorded';
const String stressSelected = 'Selected';
const String stressLastThreeHoursHeading = 'LAST 3 HOURS';
const String stressRecordedHeading = 'RECORDED STRESS';
const String stressLatestAction = 'Latest';
const String stressFullDayTooltip = 'Full day';
const String stressThreeHoursTooltip = 'Last 3 hours';

String stressInspectingHeader(String clock) => 'INSPECTING  •  $clock';

String stressTimestampCaption({
  required bool selected,
  required bool live,
  required String clock,
}) {
  final prefix = selected
      ? stressSelected
      : live
      ? stressLiveEstimate
      : stressLastRecorded;
  return '$prefix  $clock';
}

// ── Day duration breakdown ────────────────────────────────────────────────────
const String stressTotalDayHeading = 'TOTAL DAY';
const String stressExcludedLabel = 'Excluded';
const String stressNoReadingLabel = 'No reading';
const String stressAbsentValue = '—';

/// Formats a non-negative minute total as compact `Xm` or `Xh YYm`, returning
/// `—` when absent.
String formatStressMinutes(int? minutes) {
  if (minutes == null || minutes < 0) return stressAbsentValue;
  if (minutes < 60) return '${minutes}m';
  final h = minutes ~/ 60;
  final m = (minutes % 60).toString().padLeft(2, '0');
  return '${h}h ${m}m';
}

/// Formats a non-negative minute total as `H:MM hrs` for the Health tab preview
/// card, returning `—` when absent.
String formatStressHoursMinutes(int? minutes) {
  if (minutes == null || minutes < 0) return stressAbsentValue;
  final h = minutes ~/ 60;
  final m = (minutes % 60).toString().padLeft(2, '0');
  return '$h:$m hrs';
}

String stressBandDurationLine(String bandLabel, int minutes, int percent) =>
    '$bandLabel ${formatStressMinutes(minutes)} ($percent%)';

// ── Masked spans & motion disclosures ─────────────────────────────────────────
const String stressExcludedSpansHeading = 'EXCLUDED INTERVALS';
const String stressWorkoutMaskLabel = 'Workout';
const String stressMotionMaskLabel = 'High movement';
const String stressMaskedSpansNote =
    'Workout and high-movement intervals are shaded and excluded from Low, '
    'Medium, and High totals.';
const String stressMotionEstimateNote =
    'Movement filtering uses a five-minute wrist motion estimate.';
const String stressMotionNotFilteredNote =
    'Movement data was unavailable for this day. Active periods outside logged '
    'workouts are not filtered out.';
const String stressSavedTimezoneNote =
    'Shown in the timezone recorded for this day.';

String formatStressSpan(String startClock, String endClock) =>
    '$startClock–$endClock';

// ── Coverage, empty, error, and retry states ──────────────────────────────────
const String stressLoadingStatus = 'Loading saved stress readings…';
const String stressLoadErrorStatus = 'Couldn’t read saved stress readings.';
const String stressRetryAction = 'Retry';
const String stressCheckAgainAction = 'Check stored readings again';
const String stressLiveWarmupStatus =
    'Live estimate needs 4–5 minutes of clean beats. Sit still and keep this '
    'screen open.';
const String stressEmptyDayStatus =
    'No usable five-minute stress windows for this day.';
const String stressNoObservedSummary = 'No observed stress windows yet.';

String stressCoverageSummary({
  required int observedMin,
  required int excludedMin,
  required int noReadingMin,
}) {
  if (observedMin <= 0) return stressNoObservedSummary;
  return 'Observed ${formatStressMinutes(observedMin)} · '
      '$stressExcludedLabel ${formatStressMinutes(excludedMin)} · '
      '$stressNoReadingLabel ${formatStressMinutes(noReadingMin)}';
}

String stressRecordedWindowsCount(int count) => count == 1
    ? '1 recorded window · gaps excluded'
    : '$count recorded windows · gaps excluded';

String stressFooterEstimate({num? overnight}) => overnight == null
    ? 'Ryme estimate from beat timing.'
    : 'Ryme estimate from beat timing. Overnight index ${overnight.round()}/100.';

// ── Guided breathing card ─────────────────────────────────────────────────────
const String stressGuidedBreathingTitle = 'Guided breathing';
const String stressGuidedBreathingSubtitle = 'Start a paced session';

// ── Health tab Stress preview card ────────────────────────────────────────────
const String healthStressPreviewTitle = 'STRESS MONITOR';
const String healthTodaysHighStressHeading = "TODAY'S HIGH STRESS";
const String healthStressSeeTrends = 'SEE TRENDS';
const String healthHighStressEmptyNote = 'No observed stress yet today';

/// Honest Health tab preview value: returns `—` when no observed windows exist
/// so absence never masquerades as `0:00 hrs` of high stress.
String healthHighStressText({
  required int observedMin,
  required int highMin,
}) {
  if (observedMin <= 0 || highMin < 0) return stressAbsentValue;
  return formatStressHoursMinutes(highMin);
}

// ── Sleep Stress coverage copy ────────────────────────────────────────────────
const String sleepStressInsufficientCoverage =
    'Sleep stress needs at least 70% beat coverage across the night.';

String sleepStressCoverageText(double coverage) =>
    '${(coverage * 100).round()}% coverage';

/// All locked user-facing constants in this file for automated jargon audits.
const List<String> allStressCopyStrings = <String>[
  stressMonitorTitle,
  stressInfoTooltip,
  stressInfoTitle,
  stressInfoBody,
  stressDoneAction,
  stressPreviousDayTooltip,
  stressNextDayTooltip,
  stressTodayLabel,
  stressScaleMin,
  stressScaleMax,
  stressNoReadingUpper,
  stressBandLow,
  stressBandMedium,
  stressBandHigh,
  stressWaitingForBeats,
  stressLiveEstimate,
  stressLastRecorded,
  stressSelected,
  stressLastThreeHoursHeading,
  stressRecordedHeading,
  stressLatestAction,
  stressFullDayTooltip,
  stressThreeHoursTooltip,
  stressTotalDayHeading,
  stressExcludedLabel,
  stressNoReadingLabel,
  stressAbsentValue,
  stressExcludedSpansHeading,
  stressWorkoutMaskLabel,
  stressMotionMaskLabel,
  stressMaskedSpansNote,
  stressMotionEstimateNote,
  stressMotionNotFilteredNote,
  stressSavedTimezoneNote,
  stressLoadingStatus,
  stressLoadErrorStatus,
  stressRetryAction,
  stressCheckAgainAction,
  stressLiveWarmupStatus,
  stressEmptyDayStatus,
  stressNoObservedSummary,
  stressGuidedBreathingTitle,
  stressGuidedBreathingSubtitle,
  healthStressPreviewTitle,
  healthTodaysHighStressHeading,
  healthStressSeeTrends,
  healthHighStressEmptyNote,
  sleepStressInsufficientCoverage,
];
