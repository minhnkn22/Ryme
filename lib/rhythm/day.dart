// Presentation inputs only. Sensor and analytics code stays in the pinned
// protocol/analytics packages. No placeholder measurements on the device.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../ui2/sleep_ring_model.dart';
import 'muscular_copy.dart';
import 'parity_copy.dart';
import 'stress_day.dart' show StressDay;

enum Destination {
  device,
  profile,
  health,
  stress,
  journal,
  alarm,
  start,
  log,
  timeline,
  sleep,
  recovery,
  strain,
  coach,
  plan,
  steps,
  healthspan,
}

typedef NightTiming = ({int onset, int wake});
typedef TrendDay = ({String day, num? sleep, num? recovery, num? strain});
typedef StressPoint = ({int at, double score});
String clockAt(int epoch) {
  final d = DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String stressBand(double score) => score < 1
    ? 'Low'
    : score < 2
    ? 'Medium'
    : 'High';
typedef Entry = ({
  IconData icon,
  String name,
  String time,
  bool sleep,
  Map? session,
});
typedef Stat = (IconData, String, String);
typedef Score = ({
  String label,
  String detail,
  String number,
  String unit,
  double? fraction,
  Color color,
  String note,
  String explanation,
  List<Stat> stats,
  Destination route,
});

const ice = Color(0xff92b7d4),
    blue = Color(0xff009fff),
    green = Color(0xff16ec12),
    amber = Color(0xffffce39),
    red = Color(0xffff525d),
    mint = Color(0xff24dfb2);

String hours(num? v) => v == null
    ? '—'
    : '${v.round() ~/ 60}:${(v.round() % 60).toString().padLeft(2, '0')}';
String figure(num? v, [int precision = 0]) =>
    v?.toStringAsFixed(precision) ?? '—';
String count(num? value) => figure(
  value,
).replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

// Public WHOOP display bands. Never feed these presentation thresholds
// into OpenStrap readiness, notification or training decisions.
Color recoveryTint(num? value) {
  if (value == null || !value.isFinite) return const Color(0xffabb5bd);
  final pct = value.round();
  return pct <= 33
      ? red
      : pct <= 66
      ? amber
      : green;
}

/// A reading against the person's own usual range. [range] is empty when the
/// edges exist only in a raw sensor unit that must not be shown.
typedef Comparison = ({String range, int direction});

/// One Health Monitor column. [direction] is null when the reading cannot be
/// assessed (no reading, or no personal range yet), which is never a pass.
typedef MonitorColumn = ({IconData icon, String label, int? direction});

/// A provisional Recovery for the dial, with its own locked wording. Plain data
/// so this file and the web preview never load the store the seed came from.
typedef SeedDial = ({double score, String note, String explanation});

/// Tonight's alarm as the band knows it. [on] only when the band confirmed it.
typedef TonightAlarm = ({String? time, String status, bool on});

class DayReadings {
  final num? minutes,
      need,
      recovery,
      strain,
      hrv,
      resting,
      respiration,
      steps,
      energy,
      target,
      stress,
      efficiency,
      oxygen,
      performance,
      consistency,
      sleepDebt;
  final bool provisional, sleepPending;
  final String? stressLevel, recoveryReason, bedtime;
  final bool exportedRecovery, exportedStrain, absoluteTemp;
  final String? temperature;
  final List<Comparison?> comparisons;
  final List<int>? zones;
  final List<Entry> entries;
  final List<double?> pulse;
  final int? midnight;
  final StressPoint? recentStress;
  final int? strengthMin;
  final List<TrendDay> week;
  final Map<String, NightTiming> nights;
  final Map<String, double> shifts;
  final Map<String, double> openScores;
  final Set<String> fittedScores;
  final double? openTarget, openConsistency, openCoverage;
  final bool extraFailed;
  final SleepStageMin? stages;

  /// Display-only Recovery estimate. Native [recovery] always wins over it.
  final SeedDial? seed;

  /// True when an enabled WHOOP baseline (>= 14 recent WHOOP nights with
  /// Recovery signals) is already on disk, so a morning with no overnight
  /// sleep is waiting on sleep rather than building a 14-night baseline.
  final bool whoopBaselineReady;

  /// The label every seeded figure outside its own dial carries.
  final String seedTag;

  /// Seeds already published for other days of [week], still eligible today.
  /// Kept apart from [week] so an estimate never enters a stored series.
  final Map<String, double> weekSeeds;

  /// Lifting load in points, and [strain] with it added on the same scale.
  /// Only the dial may show [blended]; [strain] stays cardio for targets.
  final double? muscularPoints, blended;

  /// False on an imported day: its Strain is not ours to add to.
  final bool nativeDay;
  final bool vitalsOnly;
  final StressDay? stressDay;

  /// Days of the shown week with a saved journal entry; null when unread.
  final Set<String>? journalDays;
  const DayReadings({
    this.seed,
    this.whoopBaselineReady = false,
    this.seedTag = ParityCopy.estimateBadge,
    this.weekSeeds = const {},
    this.muscularPoints,
    this.blended,
    this.nativeDay = true,
    this.vitalsOnly = false,
    this.stressDay,
    this.journalDays,
    this.minutes,
    this.need,
    this.recovery,
    this.strain,
    this.hrv,
    this.resting,
    this.respiration,
    this.steps,
    this.energy,
    this.target,
    this.stress,
    this.stressLevel,
    this.zones,
    this.entries = const [],
    this.pulse = const [],
    this.midnight,
    this.week = const [],
    this.nights = const {},
    this.shifts = const {},
    this.openScores = const {},
    this.fittedScores = const {},
    this.openTarget,
    this.openConsistency,
    this.openCoverage,
    this.strengthMin,
    this.recentStress,
    this.stages,
    this.efficiency,
    this.bedtime,
    this.oxygen,
    this.performance,
    this.consistency,
    this.sleepDebt,
    this.temperature,
    this.absoluteTemp = false,
    this.exportedRecovery = false,
    this.exportedStrain = false,
    this.comparisons = const [],
    this.provisional = false,
    this.sleepPending = false,
    this.recoveryReason,
    this.extraFailed = false,
  });

  SleepRingModel? get sleep => minutes == null || need == null || need! <= 0
      ? null
      : sleepRingModel(durationMin: minutes!, needMin: need);
  List<Stat> get coreVitals => [
    (
      LucideIcons.activity,
      'Heart rate variability',
      hrv == null ? '—' : '${figure(hrv)} ms',
    ),
    (
      LucideIcons.heartPulse,
      'Resting heart rate',
      resting == null ? '—' : '${figure(resting)} bpm',
    ),
    (
      LucideIcons.wind,
      'Respiratory rate',
      respiration == null ? '—' : '${figure(respiration, 1)} /min',
    ),
  ];
  List<Stat> get vitals => [
    ...coreVitals,
    (
      LucideIcons.droplets,
      'Blood oxygen',
      oxygen == null ? '—' : '${figure(oxygen)}%',
    ),
    (
      LucideIcons.thermometer,
      absoluteTemp ? 'Skin temperature' : 'Skin temp. change',
      temperature ?? '—',
    ),
  ];
  int get measured =>
      [hrv, resting, respiration, oxygen, temperature].nonNulls.length;

  Comparison? _comparisonAt(int i) =>
      i < comparisons.length ? comparisons[i] : null;

  /// WHOOP's column order. [comparisons] follows [vitals].
  List<MonitorColumn> get monitor => [
    for (final (icon, label, i) in const [
      (LucideIcons.wind, ParityCopy.colResp, 2),
      (LucideIcons.droplets, ParityCopy.colSpo2, 3),
      (LucideIcons.heartPulse, ParityCopy.colRhr, 1),
      (LucideIcons.activity, ParityCopy.colHrv, 0),
      (LucideIcons.thermometer, ParityCopy.colTemp, 4),
    ])
      (icon: icon, label: label, direction: _comparisonAt(i)?.direction),
  ];
  int get assessed => monitor.where((m) => m.direction != null).length;
  int get withinRange => monitor.where((m) => m.direction == 0).length;
  String get monitorSummary => ParityCopy.healthMonitorSummary(
    withinRangeCount: withinRange,
    assessedCount: assessed,
    unavailableLabels: [
      for (final m in monitor)
        if (m.direction == null) m.label,
    ],
  );

  /// The Recovery dial is showing [seed] instead of a native score.
  bool get seeded =>
      seed != null &&
      seed!.score.isFinite &&
      recovery == null &&
      !exportedRecovery &&
      nativeDay &&
      !provisional &&
      !sleepPending &&
      !vitalsOnly;

  /// A WHOOP baseline is already loaded and enabled, and today simply has no
  /// overnight sleep/HRV/RHR readings yet — waiting on sleep, not calibration.
  bool get waitingForSleep =>
      recovery == null &&
      !seeded &&
      !exportedRecovery &&
      nativeDay &&
      !provisional &&
      !sleepPending &&
      !vitalsOnly &&
      whoopBaselineReady &&
      minutes == null &&
      hrv == null &&
      resting == null;

  /// Lifting may be added to Strain only when nothing else moved the dial: an
  /// export, an open-model score and a personal shift each rule it out.
  bool get strainBlends =>
      muscularPoints != null &&
      blended != null &&
      strain != null &&
      nativeDay &&
      !vitalsOnly &&
      !exportedStrain &&
      _adjust(_baseScores[2]).note.isEmpty;

  /// The Strain dial is showing more than cardio.
  bool get strainBlended => strainBlends && muscularPoints! > 0;
  bool exported(Destination route) => switch (route) {
    Destination.sleep => performance != null,
    Destination.recovery => exportedRecovery,
    Destination.strain => exportedStrain,
    _ => false,
  };
  String get heading {
    if (provisional || sleepPending) return 'Syncing your night';
    if (waitingForSleep) return 'No overnight sleep recorded';
    if (recovery == null && !seeded) return 'Building your baseline';
    if (openScores.containsKey('strain')) return 'Your cycle';
    if (target != null && strain != null && strain! >= target!) {
      return 'Strain target reached';
    }
    return 'Your day ahead';
  }

  String get summary {
    if (provisional || sleepPending) {
      return 'Your band is still syncing. The overnight readings may change.';
    }
    if (waitingForSleep) {
      return 'Your WHOOP baseline is ready. Wear your band overnight so Ryme can score your Recovery.';
    }
    if (recovery == null && !seeded) {
      return recoveryReason ??
          'Recovery needs enough overnight readings to establish your personal range. Tap Recovery to see what’s missing.';
    }
    final rest = minutes == null
        ? ''
        : ' You slept ${hours(minutes)}${sleep == null ? '' : ' of your ${hours(need)} sleep need'}.';
    final recoveryLabel = seeded
        ? figure(seed!.score.clamp(0.0, 100.0))
        : scores[1].number;
    if (openScores.containsKey('strain') ||
        openScores.containsKey('recovery')) {
      return 'Recovery $recoveryLabel%. ${strain == null ? '' : 'Strain ${scores[2].number}. '}${rest.trim()}';
    }
    if (target == null) return 'Your recovery is $recoveryLabel%.$rest';
    if (strain != null && strain! >= target!) {
      return 'Your ${strainBlended ? kCardioStrainLabel.toLowerCase() : 'day strain'} is ${figure(strain, 1)}, meeting your target of ${figure(target, 1)}.$rest';
    }
    return 'With $recoveryLabel% recovery, your strain target is ${figure(target, 1)}.$rest';
  }

  List<Score> get scores => [
    for (final score in _baseScores)
      switch (score.route) {
        Destination.recovery when seeded => _seeded(score),
        Destination.strain when strainBlended => _blended(score),
        _ => _adjust(score),
      },
  ];

  Score _seeded(Score s) {
    final value = seed!.score.clamp(0.0, 100.0);
    return (
      label: s.label,
      detail: s.detail,
      number: figure(value),
      unit: '%',
      fraction: value / 100,
      color: recoveryTint(value),
      note: seed!.note,
      explanation: seed!.explanation,
      stats: s.stats,
      route: s.route,
    );
  }

  Score _blended(Score s) {
    final value = blended!;
    return (
      label: s.label,
      detail: s.detail,
      number: figure(value, 1),
      unit: s.unit,
      fraction: value / 21,
      color: s.color,
      note: kStrainIncludesMuscularNote,
      explanation: kStrainBlendExplanation,
      stats: s.stats,
      route: s.route,
    );
  }

  Score _adjust(Score s) {
    final key = s.route.name;
    final open = openScores[key];
    final limitForDial = s.route == Destination.strain ? 21.0 : 100.0;
    if (open != null &&
        open.isFinite &&
        open >= 0 &&
        open <= limitForDial &&
        !exported(s.route) &&
        !provisional &&
        !sleepPending &&
        s.note.isEmpty &&
        s.fraction != null) {
      final isFit = fittedScores.contains(key);
      final explanation = switch (s.route) {
        Destination.sleep =>
          'Uses time asleep, the prior evening’s target, four-night schedule overlap and sleep efficiency. High sleep stress is not directly modeled.',
        Destination.recovery =>
          'Uses nightly HRV relative to your previous 7 and 30 nights, HRV variability, estimated sleep and schedule overlap.',
        _ =>
          'Uses logged minute heart rates from one main sleep onset to the next and a 28-night resting HR baseline. This is a cardiovascular estimate. The target and heart rate zones below are from the original model.',
      };
      return (
        label: s.label,
        detail: s.route == Destination.sleep
            ? 'Sleep performance estimate'
            : s.detail,
        number: figure(open, s.route == Destination.strain ? 1 : 0),
        unit: s.unit,
        fraction: open / limitForDial,
        color: s.route == Destination.recovery ? recoveryTint(open) : s.color,
        note: isFit ? 'Fitted model' : 'Open model',
        route: s.route,
        stats: [
          ...s.stats,
          if (s.route == Destination.sleep && openTarget != null)
            (LucideIcons.history, 'Prior evening need', hours(openTarget)),
          if (s.route == Destination.sleep && openConsistency != null)
            (
              LucideIcons.calendarDays,
              'Schedule overlap',
              '${figure(openConsistency)}%',
            ),
          if (s.route == Destination.strain && openCoverage != null)
            (
              LucideIcons.activity,
              'Minutes covered',
              '${figure(100 * openCoverage!)}%',
            ),
          (
            LucideIcons.chartNoAxesCombined,
            'Original score',
            '${s.number}${s.unit}',
          ),
        ],
        explanation:
            '${isFit ? 'Personal correction applied. ' : ''}$explanation Saved charts show the original readings.',
      );
    }
    final shift = shifts[s.route.name];
    final raw = double.tryParse(s.number);
    final strainDial = s.route == Destination.strain;
    final limit = strainDial ? 21.0 : 100.0;
    if (shift == null ||
        !shift.isFinite ||
        raw == null ||
        raw <= 0 ||
        raw > limit ||
        s.fraction == null ||
        s.note.isNotEmpty ||
        exported(s.route)) {
      return s;
    }
    final revised = (raw + shift).clamp(0.0, limit);
    return (
      label: s.label,
      detail: s.route == Destination.sleep ? 'Sleep estimate' : s.detail,
      number: figure(revised, strainDial ? 1 : 0),
      unit: s.unit,
      fraction: revised / limit,
      color: s.route == Destination.recovery ? recoveryTint(revised) : s.color,
      note: 'Personal estimate',
      route: s.route,
      stats: [
        ...s.stats,
        (
          LucideIcons.chartNoAxesCombined,
          'Local score',
          '${s.number}${s.unit}',
        ),
      ],
      explanation:
          'Adjusted by ${shift > 0 ? '+' : ''}${figure(shift, strainDial ? 1 : 0)} points based on your past WHOOP comparisons. ${s.explanation}',
    );
  }

  List<Score> get _baseScores {
    final s = sleep;
    final perf = performance;
    final z = zones;
    final hasZones = z != null && z.length == 5;
    return [
      (
        label: 'Sleep',
        detail: perf != null
            ? 'Sleep performance'
            : s == null
            ? 'Time asleep'
            : 'Sleep vs. need',
        number: perf != null
            ? figure(perf)
            : s == null
            ? hours(minutes)
            : '${s.pct}',
        unit: perf == null && s == null ? '' : '%',
        fraction: perf != null ? perf / 100 : s?.sweep,
        color: ice,
        route: Destination.sleep,
        note: perf != null
            ? 'WHOOP export'
            : sleepPending
            ? 'Syncing'
            : s == null
            ? 'Hours asleep'
            : '',
        explanation: perf != null
            ? 'Sleep Performance comes directly from your WHOOP export. Sleep efficiency measures the share of time in bed spent asleep.'
            : 'The percentage compares time asleep with your estimated sleep need. When there is no personal target, the dial shows hours and minutes only.',
        stats: [
          (LucideIcons.moon, 'Time asleep', hours(minutes)),
          (LucideIcons.bed, 'Sleep need', hours(need)),
          if (perf != null && s != null)
            (LucideIcons.target, 'Sleep vs. need', '${s.pct}%'),
          if (consistency != null)
            (
              LucideIcons.calendarDays,
              'Sleep consistency',
              '${figure(consistency)}%',
            ),
          if (sleepDebt != null)
            (LucideIcons.clock, 'Sleep debt', hours(sleepDebt)),
          (
            LucideIcons.timer,
            'Sleep efficiency',
            efficiency == null ? '—' : '${figure(efficiency! * 100)}%',
          ),
          (LucideIcons.waves, 'Deep sleep', hours(stages?.deep)),
          (LucideIcons.brain, 'REM sleep', hours(stages?.rem)),
        ],
      ),
      (
        label: 'Recovery',
        detail: 'Recovery',
        number: figure(recovery),
        unit: recovery == null ? '' : '%',
        fraction: recovery == null ? null : recovery! / 100,
        color: recoveryTint(recovery),
        note: exportedRecovery
            ? 'WHOOP export'
            : provisional
            ? 'Provisional'
            : waitingForSleep
            ? 'No sleep'
            : recovery == null
            ? 'Calibrating'
            : '',
        route: Destination.recovery,
        explanation: exportedRecovery
            ? 'This is the Recovery score saved in your WHOOP export for this morning.'
            : recovery == null && !seeded
            ? summary
            : 'OpenStrap compares eligible overnight signals with your own baseline. Heart rate variability, resting heart rate, breathing rate and settled skin temperature can contribute. This is an estimate.',
        stats: [
          ...coreVitals,
          if (perf != null)
            (LucideIcons.moon, 'Sleep performance', '${figure(perf)}%')
          else
            (LucideIcons.moon, 'Time asleep', hours(minutes)),
        ],
      ),
      (
        label: 'Strain',
        detail: 'Day strain',
        number: figure(strain, 1),
        unit: '',
        fraction: strain == null ? null : strain! / 21,
        color: blue,
        note: exportedStrain ? 'WHOOP export' : '',
        route: Destination.strain,
        explanation: exportedStrain
            ? 'This is the day Strain score saved in your WHOOP export. Your export may omit individual heart rate samples and zone durations.'
            : 'Day strain represents accumulated cardiovascular load on a 0–21 scale. The score is nonlinear. Individual workouts cannot be added together to get day strain.',
        stats: [
          (
            LucideIcons.heartPulse,
            'Heart rate zones 1–3',
            hours(hasZones ? z[0] + z[1] + z[2] : null),
          ),
          (
            LucideIcons.heartPulse,
            'Heart rate zones 4–5',
            hours(hasZones ? z[3] + z[4] : null),
          ),
          if (strengthMin != null)
            (
              LucideIcons.dumbbell,
              'Strength activity time',
              hours(strengthMin),
            ),
          (
            LucideIcons.flame,
            'Active energy',
            energy == null ? '—' : '${count(energy)} kcal',
          ),
          (LucideIcons.footprints, 'Steps', count(steps)),
          if (target != null)
            (LucideIcons.target, 'Strain target', figure(target, 1)),
        ],
      ),
    ];
  }
}
