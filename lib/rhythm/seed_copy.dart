// Locked English user-facing copy and formatters for provisional Day-1
// Recovery seeding (Slice E1).
//
// UI slices (U1 Seed badge, explainer sheet, WHOOP connect toggle; W dial and
// week-strip labels) consume these constants and formatters verbatim.
// Plain English only: always "Recovery", never technical or statistical jargon.

import 'dart:math' as math;

import 'seed.dart' show SeedInput, SeedRecovery;

/// Dial note shown under the provisional Recovery score.
const String kSeedDialNote = 'Seeded';

/// Compact estimate badge for mini-rings and week strips.
const String kSeedEstimateLabel = 'Seeded estimate';

/// Explainer sheet title.
const String kSeedExplainerTitle = 'Provisional Recovery';

/// Action label opening the explainer sheet from the Recovery breakdown.
const String kSeedLearnMoreAction = 'How seeded Recovery works';

/// Primary dismiss button label on the explainer sheet.
const String kSeedDoneAction = 'Done';

/// Section headings inside the explainer sheet.
const String kSeedInputsHeading = 'Inputs used tonight';
const String kSeedDriversHeading = 'Top drivers';
const String kSeedHowItWorksHeading = 'How this estimate works';

/// Core disclosure stating that the seeded score is a temporary estimate that
/// differs from both WHOOP's Recovery and OpenStrap's native Recovery.
const String kSeedEstimateDisclosure =
    'While your band builds 14 nights of your own history, Ryme fills the '
    'remaining nights with your recent WHOOP history (from the last 90 days) '
    'to show a provisional Recovery score. This score is an estimate that '
    'differs from both WHOOP’s Recovery and OpenStrap’s native Recovery.';

/// Disclosure explaining automatic native takeover without promising a score
/// on day 15.
const String kSeedTakeoverNote =
    'OpenStrap’s native Recovery takes over automatically as soon as your own '
    'band history is ready. Reaching 14 nights does not guarantee a native '
    'score right away if readings are too uniform or coverage is incomplete.';

/// Disclosure clarifying that canonical records and downstream features stay
/// on native values only.
const String kSeedNativeScopeNote =
    'Saved history, strain targets, notifications, Coach, and health exports '
    'keep native OpenStrap values only.';

/// Disclosure on level-alignment sensitivity during early weeks.
const String kSeedLevelCaveat =
    'When few same-night overlaps exist, level alignment can soften a real '
    'short-term shift during your first weeks.';

/// Disclosure on WHOOP source provenance and skin-temperature exclusion.
const String kSeedVendorNote =
    'Uses processed nightly values from your imported or connected WHOOP '
    'history (including older band generations). Skin temperature is never '
    'included.';

/// Note shown when inputs have different own-vs-WHOOP night splits.
const String kSeedMixedCountsNote =
    'Night counts differ by input depending on what was recorded each night.';

/// Settings toggle title (shown in explainer sheet and WHOOP connect screen).
const String kSeedToggleTitle = 'Seed early Recovery from WHOOP';

/// Settings toggle description.
const String kSeedToggleSubtitle =
    'Use recent WHOOP history while your band builds 14 nights of your own '
    'history. Turning this off hides all seeded scores immediately.';

/// Error feedback when persisting the toggle fails.
const String kSeedToggleSaveFailed =
    'Could not save that setting. Please try again.';

/// Absent reason when fewer than `14 - n_k` WHOOP nights exist in the last 90
/// days for at least two inputs.
const String kSeedAbsentInsufficientHistory =
    'Not enough recent WHOOP nights in the last 90 days. Import a newer '
    'WHOOP export or connect WHOOP.';

/// Absent reason when tonight's sleep has not yet settled.
const String kSeedAbsentProvisional =
    'Waiting for tonight’s sleep to settle before showing a provisional '
    'Recovery.';

/// Absent reason on an imported day.
const String kSeedAbsentImportedDay =
    'Imported days already show their original record and are not seeded.';

/// Absent reason while Vitals only mode is enabled.
const String kSeedAbsentVitalsOnly =
    'Provisional Recovery is hidden while Vitals only mode is on.';

/// Absent reason when the user has turned seeding off.
const String kSeedAbsentDisabled = 'WHOOP-seeded Recovery is turned off.';

/// Absent reason when a storage read/write failed.
const String kSeedAbsentStorageError =
    'Could not load provisional Recovery right now. Pull down to try again.';

/// Generic absent reason when native Recovery is unavailable for another cause.
const String kSeedAbsentNotEligible =
    'Provisional Recovery is not available for this night.';

/// Locked badge wording:
/// `Calibrating · seeded from WHOOP · X/14 native nights`
/// where `X` counts distinct eligible native nights including tonight (capped
/// at 14, not a countdown).
String seedBadgeText(int nativeNights) {
  final count = nativeNights.clamp(0, 14);
  return 'Calibrating · seeded from WHOOP · $count/14 native nights';
}

/// Human-readable metric name for a `SeedInput.label` or driver label.
String seedInputDisplayName(String label) => switch (label) {
  'HRV' => 'Heart rate variability (HRV)',
  'RHR' => 'Resting heart rate',
  'RR' => 'Respiratory rate',
  _ => label,
};

/// Short metric label for compact pills and driver chips.
String seedInputShortName(String label) => switch (label) {
  'HRV' => 'HRV',
  'RHR' => 'Resting HR',
  'RR' => 'Respiratory rate',
  _ => label,
};

/// Per-input native vs. WHOOP night count line.
String seedInputCountsText(SeedInput input) {
  if (input.refusal != null) {
    return '${input.nativeNights} own · 0 WHOOP';
  }
  return '${input.nativeNights} own · ${input.seedNights} WHOOP';
}

/// Whether active (non-refused) inputs used different native/WHOOP splits, in
/// which case the UI highlights per-input counts explicitly.
bool seedInputsHaveMixedCounts(List<SeedInput> inputs) {
  final active = [
    for (final i in inputs)
      if (i.refusal == null) (i.nativeNights, i.seedNights),
  ];
  return active.toSet().length > 1;
}

/// Short label naming how an input's WHOOP values were aligned to the band.
String seedOffsetSourceLabel(String offsetSource) => switch (offsetSource) {
  'paired' => 'Same-night pairs',
  'level' => 'Level alignment',
  'none' => 'No offset yet',
  'native' => 'Band history only',
  _ => 'Unadjusted',
};

/// Plain-English explanation of the offset source shown per input in the
/// explainer sheet.
String seedOffsetSourceExplanation(String offsetSource) =>
    switch (offsetSource) {
      'paired' =>
        'Aligned from same-night overlaps between your band and WHOOP.',
      'level' =>
        'Partially shifted toward your band’s recent level while overlaps '
            'build.',
      'none' =>
        'Uses WHOOP’s scale without a shift until at least 3 band nights are '
            'recorded.',
      'native' =>
        'Uses your own 14-night band history with no WHOOP adjustment.',
      _ => 'No alignment applied.',
    };

/// Formats a numeric offset for display in the explainer sheet (`—` when none).
String seedOffsetValueText(SeedInput input) {
  final offset = input.offset;
  if (input.refusal != null ||
      offset == null ||
      !offset.isFinite ||
      input.offsetSource == 'native') {
    return '—';
  }
  switch (input.label) {
    case 'HRV':
      final pct = (math.exp(offset) - 1.0) * 100.0;
      if (!pct.isFinite) return '—';
      final rounded = pct.round();
      if (rounded == 0) return '0%';
      return rounded > 0 ? '+$rounded%' : '$rounded%';
    case 'RHR':
      final rounded = double.parse(offset.toStringAsFixed(1));
      if (rounded == 0) return '0.0 bpm';
      final mag = rounded.abs().toStringAsFixed(1);
      return rounded > 0 ? '+$mag bpm' : '-$mag bpm';
    case 'RR':
      final rounded = double.parse(offset.toStringAsFixed(1));
      if (rounded == 0) return '0.0 rpm';
      final mag = rounded.abs().toStringAsFixed(1);
      return rounded > 0 ? '+$mag rpm' : '-$mag rpm';
    default:
      final rounded = double.parse(offset.toStringAsFixed(2));
      if (rounded == 0) return '0';
      return rounded > 0 ? '+$rounded' : '$rounded';
  }
}

/// Plain-English reason an input was left out of tonight's seeded score.
String seedRefusalText(String? refusal) => switch (refusal) {
  null => '',
  'missing_tonight' => 'Not recorded for tonight.',
  'insufficient_history' => 'Fewer than 14 combined nights in the last 90 days.',
  'large_gap' =>
    'Left out because your band and WHOOP levels sit too far apart without '
        'enough same-night pairs.',
  'degenerate_reference' =>
    'Left out because recent WHOOP readings did not vary enough to compare '
        'safely.',
  'low_dispersion' =>
    'Left out because recent readings were too uniform to score reliably.',
  'unusable_baseline' =>
    'Left out because recent readings could not be scored reliably.',
  _ => 'Left out for this night.',
};

/// Concise summary line of which inputs contributed to [seed], e.g.
/// `"Used tonight: HRV, Resting HR, Respiratory rate"`.
String seedUsedInputsSummary(SeedRecovery seed) {
  final used = [
    for (final inp in seed.inputs)
      if (inp.refusal == null) seedInputShortName(inp.label),
  ];
  if (used.isEmpty) return 'No inputs used tonight.';
  return 'Used tonight: ${used.join(', ')}';
}
