// Entry point for tool/preview.sh only. This file is never imported by the app.
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:openstrap_edge/rhythm/band_model.dart';
import 'package:openstrap_edge/rhythm/lab_view.dart';
import 'package:openstrap_edge/rhythm/score_lab.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/rhythm/dashboard.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/healthspan.dart';
import 'package:openstrap_edge/rhythm/healthspan_view.dart';
import 'package:openstrap_edge/rhythm/hubs.dart';
import 'package:openstrap_edge/rhythm/stress.dart';
import 'package:openstrap_edge/rhythm/stress_day.dart';
import 'package:openstrap_edge/rhythm/face.dart';
import 'package:openstrap_edge/ui2/sleep_ring_model.dart';

void main() => runApp(
  MaterialApp(
    title: 'Ryme · Sample week',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(
      scaffoldBackgroundColor: sheet,
      textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Manrope'),
    ),
    builder: (c, child) => ColoredBox(
      color: const Color(0xff090d0f),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: child,
        ),
      ),
    ),
    home: const Sample(),
  ),
);

class Sample extends StatefulWidget {
  const Sample({super.key});
  @override
  State<Sample> createState() => _SampleState();
}

class _SampleState extends State<Sample> {
  int offset = 0;
  int tab = 0;
  final now = DateUtils.dateOnly(DateTime.now());
  final notes = <int, String>{};
  DateTime get date => DateTime(now.year, now.month, now.day - offset);
  String get label => offset == 0
      ? 'Today'
      : MaterialLocalizations.of(context).formatShortMonthDay(date);
  List<TrendDay> get days => [
    for (int i = 6; i >= 0; i--)
      (
        day: dayLabelOf(DateTime(now.year, now.month, now.day - i)),
        recovery: [85, 58, 73, 22, 64, 87, 77][i],
        sleep: [443, 391, 422, 307, 396, 456, 432][i],
        strain: [14.2, 11.1, 15.7, 8.4, 13.1, 17.2, 10.5][i],
      ),
  ];
  List<StressPoint> readings(int index) {
    final base =
        DateTime(now.year, now.month, now.day - index).millisecondsSinceEpoch ~/
        1000;
    return [
      for (int i = 1; i <= (index == 0 ? 194 : 287); i++)
        if (i < 111 || i > 117)
          (
            at: base + i * 300,
            score: double.parse(
              ((i < 77
                          ? 0.65
                          : i < 89
                          ? 1.05
                          : 1.6) +
                      .22 * math.sin(i * .24) +
                      .09 * math.sin(i) +
                      (i > 90 && i < 99
                          ? 1.1
                          : i > 154 && i < 170
                          ? 0.7
                          : 0))
                  .toStringAsFixed(1),
            ),
          ),
    ];
  }

  StressDay curve(int index) {
    final day = days[6 - index].day;
    final start = localDayStartSec(day)!, end = localDayEndSec(day)!;
    final raw = List<int?>.filled(stressSlotCount(start, end), null);
    for (final p in readings(index)) {
      final slot = (p.at - start) ~/ kStressSlotSec - 1;
      if (slot >= 0 && slot < raw.length) raw[slot] = (p.score * 10).round();
    }
    return buildStressDay(
      day: day,
      start: start,
      end: end,
      throughTs: readings(index).last.at,
      rawScores: raw,
      motionFlags: List<bool?>.filled(raw.length, false),
      isFinal: index > 0,
    );
  }

  /// Fictional habits through the real model, so the preview cannot claim an
  /// age or a pace the app would not.
  late final Healthspan healthspan = () {
    final through = dayLabelBefore(dayLabelOf(now), 1)!;
    HealthspanInputs inputs(int days, Map<Pillar, double> values) => (
      through: through,
      pillars: {
        for (final e in values.entries)
          e.key: (
            value: e.value,
            nativeDates: {
              for (int i = 0; i < days; i++) dayLabelBefore(through, i)!,
            },
            importedDates: const {},
            reason: null,
          ),
      },
    );
    const usual = {
      Pillar.sleepHours: 7.1,
      Pillar.sleepConsistency: 74.0,
      Pillar.zones13: 190.0,
      Pillar.zones45: 24.0,
      Pillar.strength: 62.0,
      Pillar.steps: 9100.0,
      Pillar.vo2max: 46.0,
      Pillar.restingHr: 54.0,
      Pillar.leanMass: 18.4,
    };
    final lately = {
      ...usual,
      Pillar.sleepHours: 7.3,
      Pillar.steps: 10400.0,
      Pillar.restingHr: 53.0,
    };
    return healthspanOf(
      inputs(180, usual),
      inputs(30, lately),
      age: 38,
      sex: 'm',
      priorBaseline: inputs(180, usual),
      priorRecent: inputs(30, usual),
    );
  }();

  LabReport _sampleAgreement() {
    final local = <String, BandDay>{};
    final references = <String, Map<String, dynamic>>{};
    final workouts = <ActivityLabel>[];
    final today = dayLabelOf(now);
    for (int i = 0; i < 70; i++) {
      final day = dayLabelBefore(today, 70 - i)!;
      final midnight = localDayStartSec(day)!;
      final onset = midnight - 3600 + (math.sin(i) * 1200).round();
      final wake = midnight + 24300;
      final mins = ((wake - onset) / 60 * .92).roundToDouble();
      final h = 60 + math.sin(.61 * i) * 11 + math.cos(i * .7) * 4;
      final pulse = Uint8List.fromList(
        List<int>.generate(
          (localDayEndSec(day)! - midnight) ~/ 60,
          (t) => t >= 650 && t < 690
              ? 140 + i % 24
              : t < 400
              ? 53
              : 76,
        ),
      );
      local[day] = BandDay(
        day: day,
        source: 'sample',
        pulse: pulse,
        night: (start: onset, end: wake),
        asleep: mins,
        efficiency: 92,
        rest: 53,
        ceiling: 189,
        need: 485,
        nap: 0,
        hrv: h,
        weighted: h + 3 * math.sin(i),
        recovery: 60 + 13 * math.sin(i * .61),
        strain: 11 + i % 5.0,
      );
      references[day] = {
        'rmssd': h + 2 * math.sin(i * 2),
        'recovery': 60 + 26 * math.sin(.61 * i),
        'performancePct': 82 + math.cos(i) * 6,
        'sleepWake': wake,
        'asleepMin': mins - 2,
        'needMin': 489,
        'effPct': 92,
        'consistencyPct': 85 + math.sin(i) * 9,
        'strain': 10 + i % 7,
        'debtMin': 32,
        'cycle start time': onset,
        'cycle end time': midnight + 82800,
      };
      workouts.add((
        start: midnight + 650 * 60,
        end: midnight + 690 * 60,
        strain: 10 + i % 6.0,
      ));
    }
    return LabReport.evaluate(references, BandHistory(local), workouts, today);
  }

  void tool(ToolPage page) {
    if (page == ToolPage.compare) {
      final lab = _sampleAgreement();
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            backgroundColor: sheet,
            body: Container(
              decoration: sky,
              child: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 44),
                  children: [
                    const Row(
                      children: [
                        BackButton(color: white),
                        Expanded(
                          child: Text('Compare with WHOOP', style: title),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Panel(
                      Text(
                        'Fictional 70-day example. These numbers demonstrate the comparison, not measured accuracy. The iPhone app accepts your WHOOP ZIP or CSV files.',
                        style: body,
                      ),
                    ),
                    LabView(lab),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
    open(switch (page) {
      ToolPage.sleep => Destination.sleep,
      ToolPage.activity => Destination.strain,
      ToolPage.alarm => Destination.alarm,
      ToolPage.breath => Destination.stress,
      ToolPage.journal || ToolPage.insights => Destination.journal,
      ToolPage.device || ToolPage.compare => Destination.device,
      ToolPage.healthspan => Destination.healthspan,
      ToolPage.healthDetails => Destination.health,
      ToolPage.whoop ||
      ToolPage.profile ||
      ToolPage.data => Destination.profile,
    });
  }

  DayReadings get sample {
    final r = [85, 58, 73, 22, 64, 87, 77][offset];
    final random = math.Random(120 + offset);
    return DayReadings(
      minutes: [443, 391, 422, 307, 396, 456, 432][offset],
      need: 482,
      recovery: r,
      week: days.take(7 - offset).toList(),
      nights: {
        for (int i = offset; i <= 6; i++)
          days[6 - i].day: (
            onset:
                DateTime(
                  now.year,
                  now.month,
                  now.day - i,
                  0,
                  [-76, -30, -48, 51, -38, -90, -69][i],
                ).millisecondsSinceEpoch ~/
                1000,
            wake:
                DateTime(
                  now.year,
                  now.month,
                  now.day - i,
                  6,
                  27,
                ).millisecondsSinceEpoch ~/
                1000,
          ),
      },
      recentStress: readings(offset).last,
      bedtime: '10:25 pm',
      oxygen: [98, 97, 99, 97, 98, 98, 98][offset],
      temperature:
          '${['+0.2', '−0.2', '+0.1', '+0.3', '−0.1', '+0.1', '+0.2'][offset]} °C',
      comparisons: [
        (range: '56–78', direction: [1, 0, 0, -1, 0, 1, 0][offset]),
        (range: '49–56', direction: offset == 6 ? 1 : 0),
        (range: '13.8–15.3', direction: 0),
        (range: '96–99', direction: 0),
        (range: '', direction: 0),
      ],
      stressDay: curve(offset),
      journalDays: {
        for (final (i, d) in days.indexed)
          if (i.isEven) d.day,
      },
      strain: [14.2, 11.1, 15.7, 8.4, 13.1, 17.2, 10.5][offset],
      hrv: [81, 62, 70, 42, 61, 83, 78][offset],
      resting: 51 + offset,
      respiration: 14.3 + offset * .12,
      steps: 12459 - 721 * offset,
      energy: 611 - 16 * offset,
      target: 15.5,
      stress: 32 + offset * 4,
      stressLevel: offset < 3 ? 'Low' : 'Moderate',
      zones: [30, 21, 14, 19, 4],
      stages: SleepStageMin(
        deep: 87 - offset,
        rem: 112 - offset * 3,
        light: days[6 - offset].sleep!.toInt() - 199 + offset * 4,
      ),
      efficiency: .96 - .02 * offset,
      entries: [
        (
          icon: LucideIcons.footprints,
          name: 'Running',
          sleep: false,
          session: {'type': 'Running', 'strain': 10.6},
          time: '7:32 am – 8:15 am',
        ),
        (
          icon: LucideIcons.moon,
          name: 'Sleep',
          sleep: true,
          session: null,
          time:
              '${['10:44', '11:30', '11:12', '12:51', '11:22', '10:30', '10:51'][offset]} ${offset == 3 ? 'am' : 'pm'} – 6:27 am',
        ),
      ],
      midnight: date.millisecondsSinceEpoch ~/ 1000,
      pulse: List.generate(
        1440,
        (i) => i > 970 && offset == 0
            ? null
            : (i < 390
                      ? 51
                      : i > 450 && i < 495
                      ? 145
                      : 76) +
                  7 * math.sin(i / 12) +
                  random.nextDouble() * 14,
      ),
    );
  }

  Future<void> pick() async {
    final day = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(now.year, now.month, now.day - 6),
      lastDate: now,
    );
    if (day != null && mounted) {
      setState(
        () => offset = DateTime.utc(
          now.year,
          now.month,
          now.day,
        ).difference(DateTime.utc(day.year, day.month, day.day)).inDays,
      );
    }
  }

  void open(Destination dest) {
    final d = sample;
    if (dest == Destination.stress) {
      int index = offset;
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => StatefulBuilder(
            builder: (c, refresh) => StressView(
              date: index == 0 ? 'Today' : days[6 - index].day,
              points: readings(index),
              day: curve(index),
              overnight: 32 + index * 4,
              previous: index < 6 ? () => refresh(() => index++) : null,
              next: index > 0 ? () => refresh(() => index--) : null,
              status: 'Sample data  •  5-minute intervals',
              breathe: () => showDialog<void>(
                context: c,
                builder: (_) => AlertDialog(
                  title: const Text('Guided breathing'),
                  content: const Text(
                    'The iPhone app offers paced breathing sessions with your band.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
    if (dest == Destination.healthspan) {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => HealthspanDetailScreen(data: healthspan),
        ),
      );
      return;
    }
    if (dest == Destination.journal) {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (c) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            25,
            18,
            30 + MediaQuery.viewInsetsOf(c).bottom,
          ),
          child: TextFormField(
            initialValue: notes[offset],
            autofocus: true,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Journal • stored until reload',
            ),
            onChanged: (v) => notes[offset] = v,
          ),
        ),
      );
      return;
    }
    if (dest == Destination.health) {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (c) => Scaffold(
            body: Container(
              decoration: sky,
              child: SafeArea(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    const Row(
                      children: [
                        BackButton(color: white),
                        Text('Health Monitor', style: title),
                      ],
                    ),
                    const SizedBox(height: 18),
                    HealthMetrics(d, label),
                    const SizedBox(height: 18),
                    Panel(PulsePlot(d.pulse, d.midnight)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      return;
    }
    final (name, content) = switch (dest) {
      Destination.profile => (
        'Sample profile',
        'This preview uses seven fictional days. In the iPhone app, your profile includes settings, devices and data imports.',
      ),
      Destination.device => (
        'WHOOP 5.0',
        'Sample band • 65% battery. Pairing, live heart rate and history sync require the iPhone app.',
      ),
      Destination.coach => ('Coach', d.summary),
      Destination.plan => (
        'Daily outlook',
        '${d.summary}\n\nSuggested bedtime  ${d.bedtime}',
      ),
      Destination.steps => (
        'Steps',
        '${count(d.steps)} steps on this sample day.',
      ),
      Destination.timeline => (
        'Timeline',
        d.entries.reversed.map((e) => '${e.name}   ${e.time}').join('\n'),
      ),
      Destination.sleep => (
        'Sleep stages',
        'Deep  ${hours(d.stages!.deep)}\nREM  ${hours(d.stages!.rem)}\nAsleep  ${hours(d.minutes)}',
      ),
      Destination.strain => (
        'Heart rate zones',
        [
          for (final (i, z) in d.zones!.indexed) 'Zone ${i + 1}   $z min',
        ].join('\n'),
      ),
      Destination.recovery => ('Your baseline', d.scores[1].explanation),
      _ => (
        'iPhone feature',
        'Starting a workout, logging activities and setting a band alarm are available in the native build.',
      ),
    };
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: tile,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: title),
              const SizedBox(height: 14),
              Text(content, style: body),
              const SizedBox(height: 20),
              PulsePlot(d.pulse, d.midnight),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = sample;
    return Scaffold(
      body: Container(
        decoration: sky,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 3),
                child: Text(
                  'SAMPLE DATA   /   IPHONE PREVIEW',
                  style: micro.copyWith(color: subtle, fontSize: 9),
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: tab,
                  children: [
                    Dashboard(
                      date: label,
                      today: offset == 0,
                      data: d,
                      calendar: pick,
                      open: open,
                      previous: offset == 6
                          ? null
                          : () => setState(() => offset++),
                      next: offset == 0 ? null : () => setState(() => offset--),
                      alarm: (time: '6:30 am', status: 'ALARM ON', on: true),
                      journalDay: (_) => open(Destination.journal),
                      avatar: GestureDetector(
                        onTap: () => open(Destination.profile),
                        child: const CircleAvatar(
                          radius: 19,
                          backgroundColor: Color(0xff4b606f),
                          child: Text('JR', style: micro),
                        ),
                      ),
                      device: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('65% ', style: body),
                          Icon(LucideIcons.batteryMedium, color: mint),
                        ],
                      ),
                    ),
                    HealthLanding(
                      data: d,
                      linked: true,
                      healthspan: healthspan,
                      stress: curve(offset),
                      open: open,
                    ),
                    CirclePage(days, demo: true),
                    MorePage(tool),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: RhythmBar(
        index: tab,
        select: (i) => setState(() => tab = i),
        coach: () => open(Destination.coach),
      ),
    );
  }
}
