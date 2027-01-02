// Healthspan — Physiological Age and Pace of Aging (Slice E3).
//
// Pure, read-only, display-only longevity estimate on the same Gompertz
// hazard-to-years basis already shipped in `openstrap_analytics` for Fitness
// Age (`fitnessGompertzSlope = 0.09165`, Levine 2018).
//
//   Δ_i = clamp( κ · ln( HR_i(x_i) / HR_i(ref_i) ) / γ, −4, +4 )   κ = 0.5
//   A   = clamp( Σ_i Δ_i over verified scored pillars, −12, +12 )
//   PhysiologicalAge = chronologicalAge + A_180
//   PaceOfAging      = clamp( 1 + (A_30 − A_180) / 1 yr, −1.0, 3.0 )
//
// HONESTY INVARIANTS:
// - Every pillar carries an explicit `verified` flag backed by primary
//   published numbers recorded in [kHealthspanAnchors]. An unverified pillar
//   displays its value and coverage but ALWAYS yields `years: null`,
//   `scored: false`, and NEVER contributes to age or pace.
// - Never fabricate or impute missing inputs. Missing or gated pillars abstain
//   (`years: null`), never substituting reference-level 0.
// - Zones 1–3 and Zones 4–5 share one joint aerobic curve and one joint cap,
//   scored on identical covered days or neither; the Zones 4–5 marginal shift
//   is always ≤ 0 and `Δ_zones13 + Δ_zones45 == Δ_joint`.
// - Pace of Aging recomputes BOTH A_30 and A_180 on the exact verified pillar
//   intersection of the 30-day and 180-day windows ending on the same date,
//   applying total caps after selecting the intersection.
// - Prior-week comparison (`previousPace`) is computed ONLY when the prior
//   week's matched intersection has the exact same pillar set as the current
//   week; otherwise `previousPace` is null.

import 'dart:math' as math;

import 'package:openstrap_analytics/onehz.dart'
    show fitnessAge, fitnessGompertzSlope;

/// The 9 Healthspan pillars in canonical order.
enum Pillar {
  sleepHours,
  sleepConsistency,
  zones13,
  zones45,
  strength,
  steps,
  vo2max,
  restingHr,
  leanMass,
}

/// Visual pillar grouping matching the Healthspan detail screen (`Sleep`,
/// `Strain`, `Fitness`).
enum PillarGroup { sleep, strain, fitness }

/// Pillars belonging to each visual group in display order.
const List<Pillar> kSleepPillars = [Pillar.sleepConsistency, Pillar.sleepHours];
const List<Pillar> kStrainPillars = [
  Pillar.zones13,
  Pillar.zones45,
  Pillar.strength,
  Pillar.steps,
];
const List<Pillar> kFitnessPillars = [
  Pillar.vo2max,
  Pillar.restingHr,
  Pillar.leanMass,
];

/// Returns the visual group for [pillar].
PillarGroup pillarGroupOf(Pillar pillar) => switch (pillar) {
  Pillar.sleepHours || Pillar.sleepConsistency => PillarGroup.sleep,
  Pillar.zones13 ||
  Pillar.zones45 ||
  Pillar.strength ||
  Pillar.steps => PillarGroup.strain,
  Pillar.vo2max || Pillar.restingHr || Pillar.leanMass => PillarGroup.fitness,
};

/// Single-window input for one pillar.
typedef PillarInput = ({
  double? value,
  Set<String> nativeDates,
  Set<String> importedDates,
  String? reason,
});

/// Complete set of pillar inputs for a window ending on local date [through].
typedef HealthspanInputs = ({String through, Map<Pillar, PillarInput> pillars});

/// Scored (or abstaining) output for one pillar in one window.
typedef PillarResult = ({
  Pillar pillar,
  double? value,
  String unit,
  double? years,
  bool scored,
  bool verified,
  bool clamped,
  int validDays,
  int importedDays,
  String? reason,
});

/// Full Healthspan evaluation across 180-day baseline, 30-day recent, and
/// optional matched prior-week windows.
typedef Healthspan = ({
  int? age,
  double? offsetYears,
  double? physiologicalAge,
  double? pace,
  bool paceClamped,
  double? previousPace,
  List<PillarResult> baseline,
  List<PillarResult> recent,
  int scoredPillars,
  int nativeDays,
  int importedDays,
  String? ageReason,
  String? paceReason,
});

/// Disclosed attenuation constant for overlapping observational hazard ratios.
const double kHealthspanKappa = 0.5;

/// Gompertz mortality slope per year of age (Levine 2018), imported directly
/// from `openstrap_analytics`.
const double kHealthspanGompertzSlope = fitnessGompertzSlope;

/// Maximum per-pillar shift in years (±4 yr).
const double kHealthspanPillarMaxYears = 4.0;

/// Maximum total age shift in years (±12 yr).
const double kHealthspanTotalMaxYears = 12.0;

/// Pace of Aging scale bounds (`-1.0x` to `3.0x`, centered at `1.0x`).
const double kHealthspanPaceMin = -1.0;
const double kHealthspanPaceCenter = 1.0;
const double kHealthspanPaceMax = 3.0;

/// Minimum verified scored pillars for Physiological Age and Pace of Aging.
const int kHealthspanMinAgePillars = 5;
const int kHealthspanMinPacePillars = 5;

/// Window lengths and minimum valid-day gates.
const int kHealthspanBaselineWindowDays = 180;
const int kHealthspanRecentWindowDays = 30;
const int kHealthspanMinBaselineDays = 21;
const int kHealthspanMinRecentDays = 10;
const int kHealthspanMinWornMinutes = 600;

/// Supported chronological age bounds for Physiological Age and Pace.
const int kHealthspanMinAgeYears = 18;
const int kHealthspanMaxAgeYears = 110;

/// One knot `(x, hr)` on a piecewise log-linear hazard-ratio curve.
typedef HazardAnchor = ({double x, double hr});

/// Published literature anchor specification for one pillar.
class PillarAnchorSpec {
  final Pillar pillar;

  /// True ONLY when primary published hazard ratios and unit/method mapping
  /// have been confirmed from the cited source. Unverified pillars NEVER score.
  final bool verified;
  final String unit;
  final double? referenceValue;
  final List<HazardAnchor> anchors;
  final String citation;
  final String tableRef;
  final String notes;

  /// Signed, uncapped impact for a pillar with a fixed reference curve.
  double yearsAt(double x) => _yearsFromAnchors(x, this);

  const PillarAnchorSpec({
    required this.pillar,
    required this.verified,
    required this.unit,
    required this.referenceValue,
    required this.anchors,
    required this.citation,
    required this.tableRef,
    required this.notes,
  });
}

/// Shared aerobic mortality curve (Arem 2015 JAMA Intern Med, Abstract &
/// Table 2; plateau confirmed by Lee 2022 Circulation, Abstract & Results).
///
/// X-axis is moderate-equivalent minutes per week (1 MET-h/wk = 20 min/wk at
/// 3 METs):
/// - 0 MET-h/wk (0 min/wk)             → HR 1.00 (reference in paper)
/// - 0.1–<7.5 MET-h/wk (mid 75 min/wk) → HR 0.80 (95% CI 0.78–0.82)
/// - 7.5–<15 MET-h/wk (mid 225 min/wk) → HR 0.69 (95% CI 0.67–0.70)
/// - 15–<22.5 MET-h/wk (mid 375 min/wk)→ HR 0.63 (95% CI 0.62–0.65)
/// - 22.5–<40 MET-h/wk (≥600 min/wk)   → HR 0.61 (95% CI 0.59–0.62)
/// Healthspan reference: 150 moderate-equivalent min/wk (7.5 MET-h/wk).
const List<HazardAnchor> _kAerobicAnchors = [
  (x: 0.0, hr: 1.00),
  (x: 75.0, hr: 0.80),
  (x: 225.0, hr: 0.69),
  (x: 375.0, hr: 0.63),
  (x: 600.0, hr: 0.61),
];

/// Pinned literature anchor table for all 9 Healthspan pillars.
///
/// Every `verified: true` row was checked against its cited primary source;
/// unconfirmable or uncalibrated rows stay `verified: false` so they display
/// their value without contributing to the age or pace sums.
const Map<Pillar, PillarAnchorSpec> kHealthspanAnchors = {
  // 1. Yin J et al., J Am Heart Assoc 2017;6(9):e005947
  //    (doi:10.1161/JAHA.117.005947), Abstract & Results (40 prospective
  //    cohorts, >3.3M participants): U-shaped all-cause mortality with nadir
  //    at 7 h/day; pooled RR = 1.06 (95% CI 1.04–1.07) per 1-hour reduction
  //    below 7 h; pooled RR = 1.13 (95% CI 1.11–1.15) per 1-hour increment
  //    above 7 h. Held flat outside [4 h, 11 h].
  Pillar.sleepHours: PillarAnchorSpec(
    pillar: Pillar.sleepHours,
    verified: true,
    unit: 'h',
    referenceValue: 7.0,
    anchors: [
      (x: 4.0, hr: 1.191016), // 1.06^3
      (x: 5.0, hr: 1.1236), // 1.06^2
      (x: 6.0, hr: 1.06), // 1.06^1
      (x: 7.0, hr: 1.00), // nadir / reference
      (x: 8.0, hr: 1.13), // 1.13^1
      (x: 9.0, hr: 1.2769), // 1.13^2
      (x: 10.0, hr: 1.442897), // 1.13^3
      (x: 11.0, hr: 1.63047361), // 1.13^4
    ],
    citation: 'Yin et al., JAHA 2017 (doi:10.1161/JAHA.117.005947)',
    tableRef: 'Abstract & Results (40 cohorts; 7 h nadir, ×1.06/h <7 h, ×1.13/h >7 h)',
    notes: 'Cohort studies used self-reported duration; Ryme uses wrist-estimated sleep.',
  ),

  // 2. Windred DP et al., Sleep 2024;47(1):zsad253
  //    (doi:10.1093/sleep/zsad253), UK Biobank (n = 60,977).
  //    Abstract/Table 2 confirm Q5 vs Q1 HR = 0.52 (minimal) / 0.70 (fully
  //    adjusted) and Q1 < 71.6 SRI, but full five-quintile SRI medians and
  //    fully-adjusted HRs were not confirmed verbatim, and the cohort used
  //    continuous 24-hour wrist actigraphy SRI rather than night-only
  //    hypnogram SRI. Stays `verified: false` (displayed, never scored).
  Pillar.sleepConsistency: PillarAnchorSpec(
    pillar: Pillar.sleepConsistency,
    verified: false,
    unit: 'SRI',
    referenceValue: null,
    anchors: [],
    citation: 'Windred et al., Sleep 2024 (doi:10.1093/sleep/zsad253)',
    tableRef: 'Abstract & Table 2 (UK Biobank n=60,977; unverified quintile/night-grid mapping)',
    notes: 'Shown for tracking only; excluded from age score until full quintile anchors and night-only SRI calibration are verified.',
  ),

  // 3. Arem H et al., JAMA Intern Med 2015;175(6):959–967
  //    (doi:10.1001/jamainternmed.2015.0533), Abstract & Table 2 (n = 661,137);
  //    Lee DH et al., Circulation 2022;146(7):523–534
  //    (doi:10.1161/CIRCULATIONAHA.121.058162), Abstract & Results (n = 116,221).
  //    Z1–Z3 (50–80% HRmax default bands) mapped at 1× moderate-equivalent
  //    minutes/week; reference = 150 min/wk.
  Pillar.zones13: PillarAnchorSpec(
    pillar: Pillar.zones13,
    verified: true,
    unit: 'min/wk',
    referenceValue: 150.0,
    anchors: _kAerobicAnchors,
    citation: 'Arem et al., JAMA Intern Med 2015; Lee et al., Circulation 2022',
    tableRef: 'Arem 2015 Abstract & Table 2 (n=661,137); Lee 2022 plateau ≥600 min/wk',
    notes:
        'Maps default %HRmax Zones 1–3 at 1× moderate-equivalent minutes; uses native worn days once 21 exist, or imported WHOOP workout zones on their own scale until then. Intensity equivalence is an assumption for custom or reserve zones.',
  ),

  // 4. Same joint Arem 2015 / Lee 2022 aerobic curve.
  //    Z4–Z5 (80–100% HRmax) mapped at 2× moderate-equivalent minutes/week per
  //    WHO/HHS vigorous equivalence; marginal effect Δ_4 = Δ(ME_13+ME_45) − Δ(ME_13) ≤ 0.
  Pillar.zones45: PillarAnchorSpec(
    pillar: Pillar.zones45,
    verified: true,
    unit: 'min/wk',
    referenceValue: 0.0,
    anchors: _kAerobicAnchors,
    citation: 'Arem et al., JAMA Intern Med 2015; Lee et al., Circulation 2022',
    tableRef: 'Arem 2015 Abstract & Table 2; 2:1 vigorous-to-moderate equivalence, marginal over Zones 1–3',
    notes: 'Scored jointly with Zones 1–3 under a single ±4 yr aerobic cap; marginal shift is never positive.',
  ),

  // 5. Momma H et al., Br J Sports Med 2022;56(13):755–763
  //    (doi:10.1136/bjsports-2021-105061; PMC9209691), Results & Figure 3
  //    dose-response spline: J-shaped all-cause mortality curve with nadir
  //    RR = 0.83 (95% CI 0.79–0.86) at 40 min/week, returning toward 1.00 at
  //    ~130–140 min/week (held flat at 1.00 above 140 min/week due to sparse
  //    high-volume data). Reference = 0 min/week.
  Pillar.strength: PillarAnchorSpec(
    pillar: Pillar.strength,
    verified: true,
    unit: 'min/wk',
    referenceValue: 0.0,
    anchors: [
      (x: 0.0, hr: 1.00),
      (x: 40.0, hr: 0.83),
      (x: 140.0, hr: 1.00),
    ],
    citation: 'Momma et al., BJSM 2022 (doi:10.1136/bjsports-2021-105061)',
    tableRef: 'PMC9209691 Results & Fig. 3 (nadir RR 0.83 at 40 min/wk; RR 1.00 by ~140 min/wk)',
    notes: 'Held flat at 1.00 above 140 min/week where cohort observations are sparse.',
  ),

  // 6. Paluch AE et al., Lancet Public Health 2022;7(3):e219–e228
  //    (doi:10.1016/S2468-2667(21)00302-9), Abstract & Table 2 (15 cohorts,
  //    n = 47,471): quartile medians & multivariable-adjusted all-cause HRs:
  //    Q1 3,553 → 1.00; Q2 5,801 → 0.60 (0.51–0.71); Q3 7,842 → 0.55
  //    (0.49–0.62); Q4 10,901 → 0.47 (0.39–0.57). Reference = Q3 median 7,842.
  Pillar.steps: PillarAnchorSpec(
    pillar: Pillar.steps,
    verified: true,
    unit: 'steps/d',
    referenceValue: 7842.0,
    anchors: [
      (x: 3553.0, hr: 1.00),
      (x: 5801.0, hr: 0.60),
      (x: 7842.0, hr: 0.55),
      (x: 10901.0, hr: 0.47),
    ],
    citation: 'Paluch et al., Lancet Public Health 2022 (doi:10.1016/S2468-2667(21)00302-9)',
    tableRef: 'Abstract & Table 2 (15 cohorts, n=47,471; Q1–Q4 medians 3,553–10,901, ref Q3 7,842)',
    notes: 'Uses native days worn ≥10 h only; imported WHOOP steps are shown separately when wear is unknown.',
  ),

  // 7. Kodama S et al., JAMA 2009;301(19):2024–2035
  //    (doi:10.1001/jama.2009.681; RR 0.87 [0.84–0.90] per 1 MET),
  //    Loe H et al. (HUNT 3), PLoS ONE 2013;8(5):e64319 (Table 2 age/sex
  //    means), Levine ME et al., Aging 2018;10:573–591 (γ = 0.09165).
  //    Computed directly via `openstrap_analytics`'s `fitnessAge`.
  Pillar.vo2max: PillarAnchorSpec(
    pillar: Pillar.vo2max,
    verified: true,
    unit: 'mL/kg/min',
    referenceValue: null, // age & sex specific via HUNT 3
    anchors: [],
    citation: 'Kodama et al., JAMA 2009; Loe et al., PLoS ONE 2013; Levine et al., Aging 2018',
    tableRef: 'openstrap_analytics vo2max_standing.dart:119–162 (RR 0.87/MET, γ=0.09165, HUNT 3 Table 2)',
    notes: 'Uses standing run VO₂max directly through analytics fitnessAge, then applies κ = 0.5 and ±4 yr cap once.',
  ),

  // 8. Zhang D, Shen X, Qi X, CMAJ 2016;188(3):E53–E63
  //    (doi:10.1503/cmaj.150535), Abstract & Results (>1.2M participants):
  //    linear all-cause mortality increase of RR = 1.09 (95% CI 1.07–1.12) per
  //    10 bpm increment above 45 bpm. Held flat outside [45, 110] bpm;
  //    reference = 60 bpm.
  Pillar.restingHr: PillarAnchorSpec(
    pillar: Pillar.restingHr,
    verified: true,
    unit: 'bpm',
    referenceValue: 60.0,
    anchors: [
      (x: 45.0, hr: 0.8787397111385346), // 1.09^-1.5
      (x: 50.0, hr: 0.9174311926605505), // 1.09^-1
      (x: 60.0, hr: 1.00), // reference
      (x: 70.0, hr: 1.09), // 1.09^1
      (x: 80.0, hr: 1.1881), // 1.09^2
      (x: 90.0, hr: 1.295029), // 1.09^3
      (x: 100.0, hr: 1.41158161), // 1.09^4
      (x: 110.0, hr: 1.5386239549), // 1.09^5
    ],
    citation: 'Zhang, Shen & Qi, CMAJ 2016 (doi:10.1503/cmaj.150535)',
    tableRef: 'Abstract & Results (>1.2M participants; linear RR 1.09 per 10 bpm >45 bpm, ref 60 bpm)',
    notes:
        'Cohort figure is a seated clinic reading while Ryme uses nocturnal wrist resting heart rate (native once 21 nights exist, or imported WHOOP nights on their own scale until then).',
  ),

  // 9. Sedlmeier AM et al., Am J Clin Nutr 2021;113(3):639–646
  //    (doi:10.1093/ajcn/nqaa339), Abstract (7 cohorts, n = 16,155): overall
  //    mutually-adjusted BIA FFMI 21.9 vs 16.1 kg/m² HR 0.70 (0.56–0.87).
  //    Sex-specific unconfounded spline anchors and medians were not confirmed
  //    verbatim, and the published HR requires mutual adjustment for fat mass
  //    index. Stays `verified: false` (optional display only, never scored).
  Pillar.leanMass: PillarAnchorSpec(
    pillar: Pillar.leanMass,
    verified: false,
    unit: 'kg/m²',
    referenceValue: null,
    anchors: [],
    citation: 'Sedlmeier et al., AJCN 2021 (doi:10.1093/ajcn/nqaa339)',
    tableRef: 'Abstract (7 cohorts, n=16,155; mutually-adjusted FFMI 21.9 vs 16.1 HR 0.70; sex-specific unconfounded curves unverified)',
    notes: 'Optional manual entry shown as fat-free mass index; excluded from age score until sex-specific unconfounded anchors are verified.',
  ),
};

/// Normalized needle position in `[0.0, 1.0]` on the `-1.0x .. 3.0x` Pace
/// ruler, or null when [pace] is absent.
double? healthspanPacePosition(double? pace) {
  if (pace == null || !pace.isFinite) return null;
  final span = kHealthspanPaceMax - kHealthspanPaceMin;
  return ((pace - kHealthspanPaceMin) / span).clamp(0.0, 1.0).toDouble();
}

/// Evaluates Healthspan Physiological Age, Pace of Aging, and optional
/// matched prior-week Pace comparison from pre-aggregated window inputs.
Healthspan healthspanOf(
  HealthspanInputs baseline,
  HealthspanInputs recent, {
  required int? age,
  required String? sex,
  HealthspanInputs? priorBaseline,
  HealthspanInputs? priorRecent,
}) {
  final normSex = _normalizeSex(sex);
  final validAge =
      age != null &&
      age >= kHealthspanMinAgeYears &&
      age <= kHealthspanMaxAgeYears;

  final baseResults = _scoreWindow(baseline, age: age, normSex: normSex);
  final recentResults = _scoreWindow(recent, age: age, normSex: normSex);

  final baseByPillar = {for (final r in baseResults) r.pillar: r};
  final recentByPillar = {for (final r in recentResults) r.pillar: r};

  // Deduplicated date counts across baseline inputs (native priority).
  final allNative = <String>{};
  final allImported = <String>{};
  for (final input in baseline.pillars.values) {
    allNative.addAll(input.nativeDates);
    allImported.addAll(input.importedDates);
  }
  final importedOnly = allImported.difference(allNative);

  // Physiological Age from full eligible 180-day baseline set.
  final scoredBaseline = [
    for (final r in baseResults)
      if (r.scored && r.verified && r.years != null) r,
  ];
  final scoredBaselineSet = {for (final r in scoredBaseline) r.pillar};
  final hasSleep =
      scoredBaselineSet.contains(Pillar.sleepHours) ||
      scoredBaselineSet.contains(Pillar.sleepConsistency);
  final hasActivity =
      scoredBaselineSet.contains(Pillar.zones13) ||
      scoredBaselineSet.contains(Pillar.zones45) ||
      scoredBaselineSet.contains(Pillar.strength) ||
      scoredBaselineSet.contains(Pillar.steps);
  // Fitness group gate explicitly requires VO2max or RHR (pillars 7–8),
  // never optional leanMass alone.
  final hasFitness =
      scoredBaselineSet.contains(Pillar.vo2max) ||
      scoredBaselineSet.contains(Pillar.restingHr);

  double? offsetYears;
  double? physiologicalAge;
  String? ageReason;

  if (!validAge) {
    ageReason = 'Add your age (18–110) in Profile to estimate Ryme Age';
  } else if (scoredBaseline.length < kHealthspanMinAgePillars) {
    ageReason =
        'Need at least $kHealthspanMinAgePillars scored pillars '
        '(have ${scoredBaseline.length})';
  } else if (!hasSleep || !hasActivity || !hasFitness) {
    final missing = <String>[
      if (!hasSleep) 'Sleep',
      if (!hasActivity) 'Strain',
      if (!hasFitness) 'Fitness',
    ];
    ageReason = 'Need at least one scored pillar in ${missing.join(', ')}';
  } else {
    var sum = 0.0;
    for (final r in scoredBaseline) {
      sum += r.years!;
    }
    offsetYears = _cleanZero(
      sum.clamp(-kHealthspanTotalMaxYears, kHealthspanTotalMaxYears).toDouble(),
    );
    physiologicalAge = age + offsetYears;
  }

  // Pace of Aging on the exact verified intersection of baseline & recent
  // ending on the same completed local date, matching measurement scales.
  final currentPace = _computePace(
    validAge: validAge,
    baseline: baseline,
    recent: recent,
    baseByPillar: baseByPillar,
    recentByPillar: recentByPillar,
  );

  // Matched prior-week comparison: must have the EXACT same scored pillar
  // intersection and measurement scales as the current week.
  double? previousPace;
  if (currentPace.pace != null &&
      priorBaseline != null &&
      priorRecent != null &&
      priorBaseline.through == priorRecent.through &&
      priorBaseline.through.compareTo(baseline.through) < 0) {
    final priorBaseByPillar = {
      for (final r in _scoreWindow(priorBaseline, age: age, normSex: normSex))
        r.pillar: r,
    };
    final priorRecentByPillar = {
      for (final r in _scoreWindow(priorRecent, age: age, normSex: normSex))
        r.pillar: r,
    };
    final priorPace = _computePace(
      validAge: validAge,
      baseline: priorBaseline,
      recent: priorRecent,
      baseByPillar: priorBaseByPillar,
      recentByPillar: priorRecentByPillar,
    );
    if (priorPace.pace != null &&
        _samePillarSet(priorPace.intersection, currentPace.intersection) &&
        _samePillarScales(priorPace.scales, currentPace.scales)) {
      previousPace = priorPace.pace;
    }
  }

  return (
    age: validAge ? age : null,
    offsetYears: offsetYears,
    physiologicalAge: physiologicalAge,
    pace: currentPace.pace,
    paceClamped: currentPace.clamped,
    previousPace: previousPace,
    baseline: baseResults,
    recent: recentResults,
    scoredPillars: scoredBaseline.length,
    nativeDays: allNative.length,
    importedDays: importedOnly.length,
    ageReason: ageReason,
    paceReason: currentPace.reason,
  );
}

({
  double? pace,
  bool clamped,
  Set<Pillar> intersection,
  Map<Pillar, bool> scales,
  String? reason,
})
_computePace({
  required bool validAge,
  required HealthspanInputs baseline,
  required HealthspanInputs recent,
  required Map<Pillar, PillarResult> baseByPillar,
  required Map<Pillar, PillarResult> recentByPillar,
}) {
  if (!validAge) {
    return (
      pace: null,
      clamped: false,
      intersection: const {},
      scales: const {},
      reason: 'Add your age (18–110) in Profile to estimate Pace of Aging',
    );
  }
  if (baseline.through.isEmpty || baseline.through != recent.through) {
    return (
      pace: null,
      clamped: false,
      intersection: const {},
      scales: const {},
      reason: '30-day and 6-month windows must end on the same day',
    );
  }
  final intersection = <Pillar>{};
  final scales = <Pillar, bool>{};
  for (final p in Pillar.values) {
    final b = baseByPillar[p];
    final r = recentByPillar[p];
    if (b != null &&
        r != null &&
        b.scored &&
        b.verified &&
        b.years != null &&
        r.scored &&
        r.verified &&
        r.years != null) {
      final bImported = _usesImportedFallbackScale(p, baseline.pillars[p]);
      final rImported = _usesImportedFallbackScale(p, recent.pillars[p]);
      if (bImported != rImported) continue;
      intersection.add(p);
      scales[p] = bImported;
    }
  }
  if (intersection.length < kHealthspanMinPacePillars) {
    return (
      pace: null,
      clamped: false,
      intersection: intersection,
      scales: scales,
      reason:
          'Need at least $kHealthspanMinPacePillars matched pillars in both '
          '30-day and 6-month windows (have ${intersection.length})',
    );
  }
  var baseSum = 0.0;
  var recentSum = 0.0;
  for (final p in intersection) {
    baseSum += baseByPillar[p]!.years!;
    recentSum += recentByPillar[p]!.years!;
  }
  final a180 = baseSum
      .clamp(-kHealthspanTotalMaxYears, kHealthspanTotalMaxYears)
      .toDouble();
  final a30 = recentSum
      .clamp(-kHealthspanTotalMaxYears, kHealthspanTotalMaxYears)
      .toDouble();
  final rawPace = kHealthspanPaceCenter + (a30 - a180);
  final clampedPace = _cleanZero(
    rawPace.clamp(kHealthspanPaceMin, kHealthspanPaceMax).toDouble(),
  );
  final isClamped =
      rawPace < kHealthspanPaceMin - 1e-9 ||
      rawPace > kHealthspanPaceMax + 1e-9;
  return (
    pace: clampedPace,
    clamped: isClamped,
    intersection: intersection,
    scales: scales,
    reason: null,
  );
}

List<PillarResult> _scoreWindow(
  HealthspanInputs window, {
  required int? age,
  required String? normSex,
}) {
  final results = <Pillar, PillarResult>{};

  // Score joint aerobic pair (zones13 + zones45) together under one cap.
  final (z13Res, z45Res) = _scoreAerobicPair(
    window.pillars[Pillar.zones13],
    window.pillars[Pillar.zones45],
  );
  results[Pillar.zones13] = z13Res;
  results[Pillar.zones45] = z45Res;

  for (final pillar in Pillar.values) {
    if (pillar == Pillar.zones13 || pillar == Pillar.zones45) continue;
    results[pillar] = _scoreSinglePillar(
      pillar,
      window.pillars[pillar],
      age: age,
      normSex: normSex,
    );
  }

  return [for (final p in Pillar.values) results[p]!];
}

(PillarResult, PillarResult) _scoreAerobicPair(
  PillarInput? z13In,
  PillarInput? z45In,
) {
  final spec13 = kHealthspanAnchors[Pillar.zones13]!;
  final spec45 = kHealthspanAnchors[Pillar.zones45]!;

  final n13 = z13In?.nativeDates ?? const <String>{};
  final i13 = (z13In?.importedDates ?? const <String>{}).difference(n13);
  final n45 = z45In?.nativeDates ?? const <String>{};
  final i45 = (z45In?.importedDates ?? const <String>{}).difference(n45);

  final v13 = _validNonNegative(z13In?.value);
  final v45 = _validNonNegative(z45In?.value);

  PillarResult unscored(
    PillarAnchorSpec spec,
    double? value,
    int validDays,
    int importedDays,
    String? reason,
  ) => (
    pillar: spec.pillar,
    value: value,
    unit: spec.unit,
    years: null,
    scored: false,
    verified: spec.verified,
    clamped: false,
    validDays: validDays,
    importedDays: importedDays,
    reason: reason,
  );

  if (!spec13.verified || !spec45.verified) {
    return (
      unscored(
        spec13,
        v13,
        n13.length,
        i13.length,
        z13In?.reason ?? 'Anchor curve pending verification',
      ),
      unscored(
        spec45,
        v45,
        n45.length,
        i45.length,
        z45In?.reason ?? 'Anchor curve pending verification',
      ),
    );
  }

  // Both components must be present on identical covered days (either native
  // worn days, or imported WHOOP workout-zone days when native is empty), or
  // neither scores.
  final useImported =
      n13.isEmpty && n45.isEmpty && (i13.isNotEmpty || i45.isNotEmpty);
  final datesMatch = useImported
      ? _sameStringSet(i13, i45)
      : _sameStringSet(n13, n45);
  if (v13 == null || v45 == null || !datesMatch) {
    final mismatchReason = !datesMatch
        ? (useImported
              ? 'Zones 1–3 and Zones 4–5 must cover identical imported days'
              : 'Zones 1–3 and Zones 4–5 must cover identical worn days')
        : 'Both zone splits are required to score aerobic time';
    return (
      unscored(
        spec13,
        v13,
        n13.length,
        i13.length,
        z13In?.reason ?? mismatchReason,
      ),
      unscored(
        spec45,
        v45,
        n45.length,
        i45.length,
        z45In?.reason ?? mismatchReason,
      ),
    );
  }

  // Moderate-equivalent minutes: 1× for Z1–Z3, 2× for vigorous Z4–Z5.
  final me13 = v13;
  final meTotal = v13 + 2.0 * v45;
  final raw13 = _yearsFromAnchors(me13, spec13);
  final rawJoint = _yearsFromAnchors(meTotal, spec13);

  final clamped13 = _cleanZero(
    raw13
        .clamp(-kHealthspanPillarMaxYears, kHealthspanPillarMaxYears)
        .toDouble(),
  );
  final clampedJoint = _cleanZero(
    rawJoint
        .clamp(-kHealthspanPillarMaxYears, kHealthspanPillarMaxYears)
        .toDouble(),
  );
  final delta45 = _cleanZero(clampedJoint - clamped13);
  final jointClamped = rawJoint != clampedJoint;
  final c13 = raw13 != clamped13;
  final valid13 = useImported ? i13.length : n13.length;
  final valid45 = useImported ? i45.length : n45.length;

  return (
    (
      pillar: Pillar.zones13,
      value: v13,
      unit: spec13.unit,
      years: clamped13,
      scored: true,
      verified: true,
      clamped: c13,
      validDays: valid13,
      importedDays: i13.length,
      reason: z13In?.reason,
    ),
    (
      pillar: Pillar.zones45,
      value: v45,
      unit: spec45.unit,
      years: delta45,
      scored: true,
      verified: true,
      clamped: jointClamped && !c13,
      validDays: valid45,
      importedDays: i45.length,
      reason: z45In?.reason,
    ),
  );
}

PillarResult _scoreSinglePillar(
  Pillar pillar,
  PillarInput? input, {
  required int? age,
  required String? normSex,
}) {
  final spec = kHealthspanAnchors[pillar]!;
  final native = input?.nativeDates ?? const <String>{};
  final importedOnly = (input?.importedDates ?? const <String>{}).difference(
    native,
  );
  final value = _validatePillarValue(pillar, input?.value);
  final countsImported =
      pillar == Pillar.sleepHours || pillar == Pillar.strength;
  final scoredFromImportedFallback =
      pillar == Pillar.restingHr &&
      value != null &&
      native.isEmpty &&
      importedOnly.isNotEmpty;
  final validDays = scoredFromImportedFallback
      ? importedOnly.length
      : native.length + (countsImported ? importedOnly.length : 0);
  final importedDays = importedOnly.length;

  PillarResult unscored({String? reason}) => (
    pillar: pillar,
    value: value,
    unit: spec.unit,
    years: null,
    scored: false,
    verified: spec.verified,
    clamped: false,
    validDays: validDays,
    importedDays: importedDays,
    reason: reason ?? input?.reason,
  );

  // Hard verification gate: unverified pillars display their value & coverage
  // but NEVER score or contribute to age/pace.
  if (!spec.verified) {
    return unscored(
      reason:
          input?.reason ??
          (value == null
              ? null
              : 'Displayed for tracking; not included in age score'),
    );
  }

  if (value == null) {
    return unscored();
  }

  if (pillar == Pillar.vo2max) {
    if (age == null ||
        age < kHealthspanMinAgeYears ||
        age > kHealthspanMaxAgeYears ||
        normSex == null) {
      return unscored(
        reason: 'Add age (18–110) and sex in Profile to score VO₂max',
      );
    }
    final fit = fitnessAge(vo2max: value, ageYears: age, sex: normSex).value;
    if (fit == null) {
      return unscored(reason: 'VO₂max fitness age unavailable');
    }
    final raw = kHealthspanKappa * (fit.ageYears - age);
    final capped = _cleanZero(
      raw
          .clamp(-kHealthspanPillarMaxYears, kHealthspanPillarMaxYears)
          .toDouble(),
    );
    final isClamped = fit.clamped || raw != capped;
    return (
      pillar: pillar,
      value: value,
      unit: spec.unit,
      years: capped,
      scored: true,
      verified: true,
      clamped: isClamped,
      validDays: validDays,
      importedDays: importedDays,
      reason: input?.reason,
    );
  }

  final raw = _yearsFromAnchors(value, spec);
  final capped = _cleanZero(
    raw
        .clamp(-kHealthspanPillarMaxYears, kHealthspanPillarMaxYears)
        .toDouble(),
  );
  return (
    pillar: pillar,
    value: value,
    unit: spec.unit,
    years: capped,
    scored: true,
    verified: true,
    clamped: raw != capped,
    validDays: validDays,
    importedDays: importedDays,
    reason: input?.reason,
  );
}

/// Piecewise-linear interpolation in `ln(HR)` between [anchors], flat outside
/// the outer knots.
double _logHrAt(double x, List<HazardAnchor> anchors) {
  assert(anchors.isNotEmpty);
  if (x <= anchors.first.x) return math.log(anchors.first.hr);
  if (x >= anchors.last.x) return math.log(anchors.last.hr);
  for (var i = 0; i < anchors.length - 1; i++) {
    final a = anchors[i];
    final b = anchors[i + 1];
    if (x <= b.x) {
      final t = (x - a.x) / (b.x - a.x);
      final la = math.log(a.hr);
      final lb = math.log(b.hr);
      return la + t * (lb - la);
    }
  }
  return math.log(anchors.last.hr);
}

double _yearsFromAnchors(double x, PillarAnchorSpec spec) {
  final ref = spec.referenceValue!;
  final logRatio = _logHrAt(x, spec.anchors) - _logHrAt(ref, spec.anchors);
  return kHealthspanKappa * logRatio / kHealthspanGompertzSlope;
}

double? _validatePillarValue(Pillar pillar, double? v) {
  if (v == null || !v.isFinite) return null;
  return switch (pillar) {
    Pillar.sleepHours ||
    Pillar.vo2max ||
    Pillar.restingHr ||
    Pillar.leanMass => v > 0 ? v : null,
    Pillar.zones13 ||
    Pillar.zones45 ||
    Pillar.strength ||
    Pillar.steps => v >= 0 ? v : null,
    Pillar.sleepConsistency => v >= -100 && v <= 100 ? v : null,
  };
}

double? _validNonNegative(double? v) =>
    v != null && v.isFinite && v >= 0 ? v : null;

String? _normalizeSex(String? sex) {
  if (sex == null) return null;
  return switch (sex.trim().toLowerCase()) {
    'm' || 'male' => 'm',
    'f' || 'female' => 'f',
    _ => null,
  };
}

bool _usesImportedFallbackScale(Pillar pillar, PillarInput? input) {
  if (pillar != Pillar.restingHr &&
      pillar != Pillar.zones13 &&
      pillar != Pillar.zones45) {
    return false;
  }
  if (input == null || input.value == null) return false;
  return input.nativeDates.isEmpty && input.importedDates.isNotEmpty;
}

bool _samePillarScales(Map<Pillar, bool> a, Map<Pillar, bool> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}

bool _sameStringSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

bool _samePillarSet(Set<Pillar> a, Set<Pillar> b) =>
    a.length == b.length && a.containsAll(b);

double _cleanZero(double v) => v == 0 ? 0.0 : v;
