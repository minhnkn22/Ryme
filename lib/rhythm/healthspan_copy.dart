// Locked English user-facing copy and formatters for Healthspan (Slice E3).
//
// Consumed verbatim by U2 (Health Hero Orb, Pace of Aging -1.0x..3.0x Ruler,
// Full Healthspan 9-Pillar screen, Lean Mass entry sheet, and Method & Sources
// sheet).
//
// Plain English only in all user-facing strings outside the Method & Sources
// section (no banned jargon: Readiness, RMSSD, SDNN, TRIMP, baseline, z-score,
// percentile, Baevsky, Lipponen, Tarvainen, Keytel, Mifflin, derived, MET).

import 'healthspan.dart';

/// Locked copy and formatters for all Healthspan surfaces.
class HealthspanCopy {
  HealthspanCopy._();

  // ── Shared labels & placeholders ──────────────────────────────────────────
  static const absentValue = '—';
  static const absentImpactYears = '-- years';
  static const estimateBadge = 'ESTIMATE';
  static const vitalsOnlyTitle = 'Vitals only mode is on';
  static const vitalsOnlyBody =
      'Ryme Age and Pace of Aging are hidden while Vitals only mode is active. '
      'Individual pillar readings stay visible below.';
  static const loadErrorTitle = 'Could not load Healthspan';
  static const loadErrorBody =
      'Your stored history is intact. Pull down or tap Try again.';
  static const retryAction = 'Try again';

  // ── Health Tab Hero Orb ───────────────────────────────────────────────────
  static const rymeAgeLabel = 'RYME AGE';
  static const notEnoughDataYet = 'Not enough data yet';
  static const matchesYourAge = 'Matches your age';

  static String physiologicalAgeValue(double? physiologicalAge) =>
      physiologicalAge == null || !physiologicalAge.isFinite
      ? absentValue
      : physiologicalAge.toStringAsFixed(1);

  /// Formats `"3.2 years younger"`, `"1.4 years older"`, `"Matches your age"`,
  /// or `"Not enough data yet"`.
  static String ageDeltaText(double? offsetYears) {
    if (offsetYears == null || !offsetYears.isFinite) return notEnoughDataYet;
    final rounded = double.parse(offsetYears.toStringAsFixed(1));
    if (rounded == 0) return matchesYourAge;
    final mag = rounded.abs().toStringAsFixed(1);
    final unit = mag == '1.0' ? 'year' : 'years';
    return rounded < 0 ? '$mag $unit younger' : '$mag $unit older';
  }

  /// Uppercase compact delta for the collapsed pinned summary bar.
  static String collapsedAgeDeltaText(double? offsetYears) {
    if (offsetYears == null || !offsetYears.isFinite) return absentValue;
    final rounded = double.parse(offsetYears.toStringAsFixed(1));
    if (rounded == 0) return 'MATCHES AGE';
    final mag = rounded.abs().toStringAsFixed(1);
    final unit = mag == '1.0' ? 'YEAR' : 'YEARS';
    return rounded < 0 ? '$mag $unit YOUNGER' : '$mag $unit OLDER';
  }

  // ── Pace of Aging (-1.0x to 3.0x Ruler) ───────────────────────────────────
  static const paceOfAgingTitle = 'PACE OF AGING';
  static const paceSlow = 'Slow';
  static const paceFast = 'Fast';
  static const paceMinTick = '-1.0x';
  static const paceCenterTick = '1.0x';
  static const paceMaxTick = '3.0x';
  static const paceSlowerVsLastWeek = '▼ slower vs. last week';
  static const paceFasterVsLastWeek = '▲ faster vs. last week';
  static const goToHealthspan = 'GO TO HEALTHSPAN';

  /// Short transparent disclosure for the Pace of Aging card.
  static const paceFormulaDisclosure =
      'Experimental Ryme estimate. The ruler scale matches WHOOP; the formula '
      'is Ryme’s.';

  /// Formats Pace numeral to one decimal with explicit bound markers when
  /// clipped (`≤-1.0×` / `≥3.0×`).
  static String paceValueText(double? pace, {bool clamped = false}) {
    if (pace == null || !pace.isFinite) return absentValue;
    final rounded = double.parse(pace.toStringAsFixed(1));
    final normalized = rounded == 0 ? 0.0 : rounded;
    final text = '${normalized.toStringAsFixed(1)}×';
    if (!clamped) return text;
    if (pace <= kHealthspanPaceMin) return '≤-1.0×';
    if (pace >= kHealthspanPaceMax) return '≥3.0×';
    return text;
  }

  /// Returns `▼ slower vs. last week` or `▲ faster vs. last week` ONLY when
  /// both values are finite and differ at one-decimal display precision.
  /// Returns null for missing, incomparable, or equal displayed values.
  static String? paceDirectionText({
    required double? pace,
    required double? previousPace,
  }) {
    if (pace == null ||
        previousPace == null ||
        !pace.isFinite ||
        !previousPace.isFinite) {
      return null;
    }
    final cur = double.parse(pace.toStringAsFixed(1));
    final prev = double.parse(previousPace.toStringAsFixed(1));
    if (cur == prev) return null;
    return cur < prev ? paceSlowerVsLastWeek : paceFasterVsLastWeek;
  }

  /// Returns true when current pace is slower (lower) than [previousPace] at
  /// display precision; null when equal or incomparable.
  static bool? paceIsSlower({
    required double? pace,
    required double? previousPace,
  }) {
    if (pace == null ||
        previousPace == null ||
        !pace.isFinite ||
        !previousPace.isFinite) {
      return null;
    }
    final cur = double.parse(pace.toStringAsFixed(1));
    final prev = double.parse(previousPace.toStringAsFixed(1));
    if (cur == prev) return null;
    return cur < prev;
  }

  // ── Full Healthspan Detail Header & Groups ────────────────────────────────
  static const healthspanTitle = 'HEALTHSPAN';
  static const methodInfoTooltip = 'Method and sources';
  static const previousWindowTooltip = 'Previous week';
  static const nextWindowTooltip = 'Next week';
  static const groupLegend = '▼ 6 Month avg.  |  ▲ 30 Day avg.';
  static const viewTrendAction = 'VIEW TREND';
  static const notScoredYet = 'Not scored yet';
  static const optionalTapToEnter = 'Optional · Tap to enter';
  static const trackedNotScoredBadge = 'Tracked · not scored';

  static String headerSubtitle(int scoredPillars, {int total = 9}) =>
      'ESTIMATE · $scoredPillars OF $total PILLARS';

  static String groupTitle(PillarGroup group) => switch (group) {
    PillarGroup.sleep => 'Sleep',
    PillarGroup.strain => 'Strain',
    PillarGroup.fitness => 'Fitness',
  };

  /// Uppercase pillar title matching WHOOP 5.84.0 detail anatomy.
  static String pillarTitle(Pillar pillar) => switch (pillar) {
    Pillar.sleepConsistency => 'SLEEP CONSISTENCY',
    Pillar.sleepHours => 'HOURS OF SLEEP',
    Pillar.zones13 => 'TIME IN HR ZONES 1-3 (WEEKLY)',
    Pillar.zones45 => 'TIME IN HR ZONES 4-5 (WEEKLY)',
    Pillar.strength => 'STRENGTH ACTIVITY TIME (WEEKLY)',
    Pillar.steps => 'STEPS',
    Pillar.vo2max => 'VO₂ MAX',
    Pillar.restingHr => 'RHR',
    Pillar.leanMass => 'LEAN BODY MASS',
  };

  /// Low/high scale labels and direction for each pillar's 10-segment bar.
  static ({String low, String high, double min, double max, bool lowerIsBetter})
  pillarScale(Pillar pillar) => switch (pillar) {
    Pillar.sleepConsistency => (
      low: '40',
      high: '100',
      min: 40.0,
      max: 100.0,
      lowerIsBetter: false,
    ),
    Pillar.sleepHours => (
      low: '5h',
      high: '8h',
      min: 5.0,
      max: 8.0,
      lowerIsBetter: false,
    ),
    Pillar.zones13 => (
      low: '0h',
      high: '3h',
      min: 0.0,
      max: 180.0,
      lowerIsBetter: false,
    ),
    Pillar.zones45 => (
      low: '0h',
      high: '1h',
      min: 0.0,
      max: 60.0,
      lowerIsBetter: false,
    ),
    Pillar.strength => (
      low: '0h',
      high: '2h',
      min: 0.0,
      max: 120.0,
      lowerIsBetter: false,
    ),
    Pillar.steps => (
      low: '0K',
      high: '16K',
      min: 0.0,
      max: 16000.0,
      lowerIsBetter: false,
    ),
    Pillar.vo2max => (
      low: '15',
      high: '70 ml/kg/min',
      min: 15.0,
      max: 70.0,
      lowerIsBetter: false,
    ),
    Pillar.restingHr => (
      low: '40 bpm',
      high: '80 bpm',
      min: 40.0,
      max: 80.0,
      lowerIsBetter: true,
    ),
    Pillar.leanMass => (
      low: '14',
      high: '24 kg/m²',
      min: 14.0,
      max: 24.0,
      lowerIsBetter: false,
    ),
  };

  /// Formats a pillar's headline measurement for the marker bubble.
  static String formatPillarValue(Pillar pillar, double? value) {
    if (value == null || !value.isFinite) return absentValue;
    return switch (pillar) {
      Pillar.sleepHours => _formatHoursFromHours(value),
      Pillar.sleepConsistency => '${value.round()} SRI',
      Pillar.zones13 ||
      Pillar.zones45 ||
      Pillar.strength => _formatHoursFromMinutes(value),
      Pillar.steps => _formatSteps(value),
      Pillar.vo2max => '${value.round()} ml/kg/min',
      Pillar.restingHr => '${value.round()} bpm',
      Pillar.leanMass => '${value.toStringAsFixed(1)} kg/m²',
    };
  }

  /// Formats a pillar's right-aligned age impact (`"-1.1 years"`, `"+0.9 years"`,
  /// `"0.0 years"`, or `"-- years"`). Adds `≤` when VO₂max hit the age-18 floor
  /// or negative cap, and `≥` when positive cap applied.
  static String formatImpactYears(PillarResult result) {
    if (!result.scored || !result.verified || result.years == null) {
      return absentImpactYears;
    }
    final raw = result.years!;
    if (!raw.isFinite) return absentImpactYears;
    final rounded = double.parse(raw.toStringAsFixed(1));
    final normalized = rounded == 0 ? 0.0 : rounded;
    final sign = normalized > 0 ? '+' : '';
    final unit = normalized.abs() == 1.0 ? 'year' : 'years';
    final prefix = result.clamped
        ? (normalized < 0 ? '≤' : (normalized > 0 ? '≥' : ''))
        : '';
    return '$prefix$sign${normalized.toStringAsFixed(1)} $unit';
  }

  /// Plain-English explanation shown when a pillar row is expanded.
  static String pillarExplanation(Pillar pillar) => switch (pillar) {
    Pillar.sleepHours =>
      'Average nightly sleep over the past 6 months compared against the '
          '7-hour reference from long-term sleep studies.',
    Pillar.sleepConsistency =>
      'Measures how closely your sleep and wake times align from one night to '
          'the next using the Sleep Regularity Index. Tracked here while full '
          'night-only scoring calibration is verified.',
    Pillar.zones13 =>
      'Weekly time in Heart Rate Zones 1–3 on days worn at least 10 hours '
          '(or imported WHOOP workout zones until 21 native days are '
          'recorded), scored on a joint aerobic curve anchored at 150 minutes '
          'per week.',
    Pillar.zones45 =>
      'Weekly time in Heart Rate Zones 4–5 counted alongside Zones 1–3 under '
          'one shared aerobic cap. Vigorous time adds credit and never '
          'penalises the score.',
    Pillar.strength =>
      'Weekly strength activity time across completed non-private workouts on '
          'observed days, with overlapping sessions counted once.',
    Pillar.steps =>
      'Average daily steps on native days worn at least 10 hours. Imported '
          'WHOOP steps are tracked separately because wear time is unknown.',
    Pillar.vo2max =>
      'Standing aerobic fitness from recent outdoor runs compared with '
          'age- and sex-specific norms.',
    Pillar.restingHr =>
      'Median nightly resting heart rate. Uses your band once 21 native '
          'nights are recorded, or imported WHOOP nights on their own scale '
          'until then. Note: published cohort studies measured seated clinic '
          'heart rate, while Ryme reads nocturnal wrist resting heart rate.',
    Pillar.leanMass =>
      'Optional fat-free mass index from a dated manual lean mass entry and '
          'your Profile height. Tracked here without changing your Ryme Age.',
  };

  /// Status headline shown inside an expanded pillar row.
  static String pillarStatusHeadline(PillarResult result) {
    if (!result.verified) {
      if (result.value == null) {
        return result.pillar == Pillar.leanMass
            ? optionalTapToEnter
            : notScoredYet;
      }
      return trackedNotScoredBadge;
    }
    if (!result.scored || result.years == null) {
      return notScoredYet;
    }
    final y = double.parse(result.years!.toStringAsFixed(1));
    if (y < 0) return 'Lowering your estimated age';
    if (y > 0) return 'Adding to your estimated age';
    return 'At the reference level';
  }

  /// Data provenance summary line for a pillar row or summary header.
  static String dataCompositionText({
    required int nativeDays,
    required int importedDays,
    bool importedIncluded = false,
  }) {
    final nLabel = '$nativeDays ${nativeDays == 1 ? 'native day' : 'native days'}';
    if (importedDays <= 0) return nLabel;
    final iLabel =
        '$importedDays ${importedDays == 1 ? 'imported day' : 'imported days'}';
    return importedIncluded
        ? '$nLabel · $iLabel included'
        : '$nLabel · $iLabel not scored';
  }

  // ── Lean Mass Manual Entry Sheet ──────────────────────────────────────────
  static const leanMassSheetTitle = 'Lean body mass';
  static const leanMassSheetSubtitle =
      'Enter a dated lean mass measurement (for example from a DEXA scan or '
      'body composition scale). Used to show your fat-free mass index.';
  static const leanMassKgLabel = 'Lean mass (kg)';
  static const leanMassKgHint = 'e.g. 58.4';
  static const leanMassDateLabel = 'Date measured';
  static const leanMassSaveAction = 'Save';
  static const leanMassClearAction = 'Clear entry';
  static const leanMassCancelAction = 'Cancel';
  static const leanMassInvalidKgError = 'Enter a positive weight in kg.';
  static const leanMassFutureDateError =
      'Measurement date cannot be in the future.';
  static const leanMassNeedsHeightHint =
      'Add your height in Profile to calculate fat-free mass index.';

  // ── Method & Sources Sheet (technical terms allowed here) ─────────────────
  static const methodSheetTitle = 'Method & Sources';
  static const methodSheetIntro =
      'Ryme Healthspan is an experimental wellness estimate, not a clinical '
      'forecast or biological-age clock. Each verified pillar converts its '
      'published all-cause mortality hazard ratio into an equivalent shift in '
      'years using the Gompertz slope (γ = 0.09165/yr, Levine 2018) already '
      'used by Fitness Age, halved by κ = 0.5 to account for overlap across '
      'observational cohorts.';
  static const methodSheetCaps =
      'Each pillar is capped at ±4.0 years and the total age offset at ±12.0 '
      'years. Ryme Age requires at least 5 verified scored pillars covering '
      'Sleep, Strain, and Fitness. Pace of Aging compares your 30-day and '
      '6-month windows on the exact same verified pillar set (at least 5 '
      'pillars), mapped onto a −1.0× to 3.0× ruler centered at 1.0×. Values '
      'below 0.0× reflect a downward shift in this model, never literal '
      'reversal of aging.';
  static const methodSheetVerifiedLabel = 'Verified · scored';
  static const methodSheetUnverifiedLabel = 'Unverified · display only';
  static const methodSheetSourcesHeading = 'Published sources';

  /// Formatted source summary for one pillar in the Method & Sources sheet.
  static ({String title, String status, String citation, String details})
  methodSourceEntry(Pillar pillar) {
    final spec = kHealthspanAnchors[pillar]!;
    return (
      title: pillarTitle(pillar),
      status: spec.verified
          ? methodSheetVerifiedLabel
          : methodSheetUnverifiedLabel,
      citation: spec.citation,
      details: '${spec.tableRef}. ${spec.notes}',
    );
  }

  static String _formatHoursFromHours(double hours) {
    final totalMin = (hours * 60.0).round();
    return _formatHoursFromMinutes(totalMin.toDouble());
  }

  static String _formatHoursFromMinutes(double minutes) {
    final total = minutes.round();
    final h = total ~/ 60;
    final m = total % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m.toString().padLeft(2, '0')}m';
  }

  static String _formatSteps(double steps) {
    final rounded = steps.round();
    if (rounded >= 1000) {
      final s = rounded.toString();
      final buf = StringBuffer();
      for (var i = 0; i < s.length; i++) {
        if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
        buf.write(s[i]);
      }
      return buf.toString();
    }
    return '$rounded';
  }
}
