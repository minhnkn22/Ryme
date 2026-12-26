// Entry point for tool/preview.sh only. This file is never imported by the app.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:openstrap_edge/rhythm/dashboard.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/face.dart';
import 'package:openstrap_edge/ui2/sleep_ring_model.dart';

void main() => runApp(
  MaterialApp(
    title: 'Rhythm · Sample week',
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
  DayReadings get sample {
    final r = [85, 58, 73, 22, 64, 87, 77][offset];
    final random = math.Random(120 + offset);
    return DayReadings(
      minutes: [443, 391, 422, 307, 396, 456, 432][offset],
      need: 482,
      recovery: r,
      bedtime: '10:25 pm',
      oxygen: [98, 97, 99, 97, 98, 98, 98][offset],
      temperature:
          '${['+0.2', '−0.2', '+0.1', '+0.3', '−0.1', '+0.1', '+0.2'][offset]} °C',
      comparisons: [
        (range: '56–78', direction: [1, 0, 0, -1, 0, 1, 0][offset]),
        (range: '49–56', direction: offset == 6 ? 1 : 0),
        (range: '13.8–15.3', direction: 0),
      ],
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
      stages: SleepStageMin(deep: 87 - offset, rem: 112 - offset * 3),
      efficiency: .96 - .02 * offset,
      entries: [
        (
          icon: LucideIcons.footprints,
          name: 'Running',
          sleep: false,
          time: '7:32 am – 8:15 am',
        ),
        (
          icon: LucideIcons.moon,
          name: 'Sleep',
          sleep: true,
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
      Destination.stress => (
        'Overnight stress',
        '${d.stress} / 100 • ${d.stressLevel}\nBased on the overnight distribution of beat intervals.',
      ),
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
                child: tab == 0
                    ? Dashboard(
                        date: label,
                        today: offset == 0,
                        data: d,
                        calendar: pick,
                        open: open,
                        previous: offset == 6
                            ? null
                            : () => setState(() => offset++),
                        next: offset == 0
                            ? null
                            : () => setState(() => offset--),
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
                      )
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          Text(
                            ['', 'Sleep', 'Activity', 'Health'][tab],
                            style: title,
                          ),
                          const SizedBox(height: 24),
                          if (tab != 3)
                            Center(
                              child: SizedBox(
                                width: 225,
                                child: Dial(
                                  d.scores[tab == 1 ? 0 : 2],
                                  big: true,
                                ),
                              ),
                            ),
                          const SizedBox(height: 20),
                          if (tab == 3)
                            HealthMetrics(d, label)
                          else
                            Metrics(d.scores[tab == 1 ? 0 : 2].stats),
                          const SizedBox(height: 14),
                          Panel(
                            PulsePlot(d.pulse, d.midnight),
                            tap: () => open(Destination.timeline),
                          ),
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
