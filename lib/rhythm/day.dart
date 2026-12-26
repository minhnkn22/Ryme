// Presentation inputs only. Sensor and analytics code stays in the pinned
// protocol/analytics packages. No placeholder measurements on the device.
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../ui2/sleep_ring_model.dart';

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
}

typedef Entry = ({IconData icon, String name, String time, bool sleep});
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
      efficiency;
  final bool provisional, sleepPending;
  final String? stressLevel, recoveryReason, bedtime;
  final Color recoveryColor;
  final List<int>? zones;
  final List<Entry> entries;
  final List<double?> pulse;
  final int? midnight;
  final bool extraFailed;
  final SleepStageMin? stages;
  const DayReadings({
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
    this.stages,
    this.efficiency,
    this.bedtime,
    this.recoveryColor = green,
    this.provisional = false,
    this.sleepPending = false,
    this.recoveryReason,
    this.extraFailed = false,
  });

  SleepRingModel? get sleep => minutes == null || need == null || need! <= 0
      ? null
      : sleepRingModel(durationMin: minutes!, needMin: need);
  List<Stat> get vitals => [
    (LucideIcons.activity, 'Heart rate variability', '${figure(hrv)} ms'),
    (LucideIcons.heartPulse, 'Resting heart rate', '${figure(resting)} bpm'),
    (LucideIcons.wind, 'Respiratory rate', '${figure(respiration, 1)} /min'),
  ];
  int get measured => [hrv, resting, respiration].whereType<num>().length;
  String get heading {
    if (provisional || sleepPending) return 'Syncing your night';
    if (recovery == null) return 'Building your baseline';
    if (target != null && strain != null && strain! >= target!) {
      return 'Strain target reached';
    }
    return 'Daily outlook';
  }

  String get summary {
    if (provisional || sleepPending) {
      return 'Your band is still syncing. The overnight readings may change.';
    }
    if (recovery == null) {
      return recoveryReason ??
          'Recovery needs enough overnight readings to establish your personal range. Tap Recovery to see what’s missing.';
    }
    final rest = minutes == null
        ? ''
        : ' You slept ${hours(minutes)}${sleep == null ? '' : ' of your ${hours(need)} sleep need'}.';
    if (target == null) return 'Your recovery is ${figure(recovery)}%.$rest';
    if (strain != null && strain! >= target!) {
      return 'Your day strain is ${figure(strain, 1)}, meeting your target of ${figure(target, 1)}.$rest';
    }
    return 'With ${figure(recovery)}% recovery, your strain target is ${figure(target, 1)}.$rest';
  }

  List<Score> get scores {
    final s = sleep;
    final z = zones;
    final hasZones = z != null && z.length == 5;
    return [
      (
        label: 'Sleep',
        detail: s == null ? 'Time asleep' : 'Sleep vs. need',
        number: s == null ? hours(minutes) : '${s.pct}',
        unit: s == null ? '' : '%',
        fraction: s?.sweep,
        color: ice,
        route: Destination.sleep,
        note: sleepPending
            ? 'Syncing'
            : s == null
            ? 'Hours asleep'
            : '',
        explanation:
            'The percentage compares time asleep with your estimated sleep need. When there is no personal target, the dial shows hours and minutes only.',
        stats: [
          (LucideIcons.moon, 'Time asleep', hours(minutes)),
          (LucideIcons.bed, 'Sleep need', hours(need)),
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
        color: recoveryColor,
        note: provisional
            ? 'Provisional'
            : recovery == null
            ? 'Calibrating'
            : '',
        route: Destination.recovery,
        explanation: recovery == null
            ? summary
            : 'OpenStrap compares eligible overnight signals with your own baseline. Heart rate variability, resting heart rate, breathing rate and settled skin temperature can contribute. This is an estimate.',
        stats: [...vitals, (LucideIcons.moon, 'Time asleep', hours(minutes))],
      ),
      (
        label: 'Strain',
        detail: 'Day strain',
        number: figure(strain, 1),
        unit: '',
        fraction: strain == null ? null : strain! / 21,
        color: blue,
        note: '',
        route: Destination.strain,
        explanation:
            'Day strain represents accumulated cardiovascular load on a 0–21 scale. The score is nonlinear. Individual workouts cannot be added together to get day strain.',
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
