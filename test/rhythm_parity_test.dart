import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/compute/stress_windows.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/rhythm/calibration.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/hubs.dart';
import 'package:openstrap_edge/rhythm/dashboard.dart';
import 'package:openstrap_edge/rhythm/face.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/rhythm/live_stress.dart';
import 'package:openstrap_edge/rhythm/native.dart';
import 'package:openstrap_edge/rhythm/rr_history.dart';
import 'package:openstrap_edge/rhythm/stress.dart';
import 'package:openstrap_edge/ui2/app_shell.dart';
import 'package:openstrap_edge/ui2/theme.dart';

class _Workouts extends LocalRepository {
  @override
  Future<Map<String, dynamic>> getDayTimeline(String date) async => {
    'date': date,
    'day_start': localDayStartSec(date),
    'sessions': [
      {
        'id': 'alpha',
        'type': 'Running',
        'start_ts': 1769904000,
        'end_ts': 1769904300,
      },
      {
        'id': 'beta',
        'type': 'Powerlifting',
        'start_ts': 1769904000,
        'end_ts': 1769904600,
      },
    ],
  };
}

void main() {
  const base = 1700000000;
  final beats = List.generate(
    290,
    (i) => (1000 + 70 * math.sin(i * .19) + 12 * math.cos(i * .12))
        .roundToDouble(),
  );
  final times = List.generate(beats.length, (i) => (base + i) * 1000.0);
  test('clean five-minute RR block produces a bounded stress estimate', () {
    expect(stressBlock(beats, times), inInclusiveRange(0, 3));
    expect(stressBlock(beats.sublist(60), times.sublist(60)), isNull);
    expect(stressBlock(beats.sublist(100), times.sublist(100)), isNull);
    expect(stressBlock(List.filled(290, 1000), times), isNull);
    expect(
      stressBlock(
        [...beats]..removeRange(120, 170),
        [...times]..removeRange(120, 170),
      ),
      isNull,
    );
    expect(stressBlock([...beats]..[0] = double.nan, times), isNull);
  });
  test('history rejects mixed devices, bad beats and partial blocks', () {
    final rows = [
      for (int i = 0; i < beats.length; i++)
        <String, dynamic>{
          'device_id': 'A',
          'beat_ts_ms': times[i],
          'rr_ms': beats[i],
        },
    ];
    expect(pointsForRows(rows, base, base + 300).single.at, base + 289);
    expect(pointsForRows(rows, base, base + 200), isEmpty);
    rows.first['device_id'] = 'B';
    expect(pointsForRows(rows, base, base + 300), isEmpty);
    for (final r in rows) {
      r['rr_ms'] = -1;
      r['device_id'] = 'A';
    }
    expect(pointsForRows(rows, base, base + 300), isEmpty);
  });
  test('live feed ignores replay and clears on timeout or source change', () {
    final window = BeatWindow();
    void fill() {
      for (int i = 0; i < beats.length; i++) {
        window.add('A', base + i, [beats[i].round()], times[i].toInt());
      }
    }

    fill();
    final last = times.last.toInt();
    window.add('A', base + 289, [900], last);
    expect(window.beats.length, beats.length);
    expect(window.read('A', last)?.score, stressBlock(beats, times));
    expect(window.read('A', last + 11000), isNull);
    expect(window.beats, isEmpty);
    fill();
    expect(window.read('B', last), isNull);
    expect(window.beats, isEmpty);
    window.add('B', base, [990], last);
    expect(window.beats, isEmpty);
  });
  test('strength minutes are clipped to the day and never counted twice', () {
    expect(
      strengthDuration(
        [
          {'type': 'weight_training', 'start_ts': 0, 'end_ts': 300},
          {'type': 'Powerlifting', 'start_ts': 240, 'end_ts': 420},
          {'type': 'Running', 'start_ts': 420, 'end_ts': 600},
        ],
        60,
        600,
      ),
      6,
    );
    expect(strengthDuration([], 0, 1200), isNull);
  });
  final matches = <MatchDay>[
    for (int i = 1; i <= 28; i++)
      (
        day: dayLabelOf(DateTime(2026, 1, i)),
        local: 50.0 + i,
        reference: 55.0 + i,
      ),
  ];
  test(
    'calibration fits earlier nights and validates on unseen later nights',
    () {
      final result = Calibration.fit(matches.reversed.toList(), strain: false)!;
      expect(result.through, '2026-01-28');
      expect(result.shift, 5);
      expect(result.before, 5);
      expect(result.after, 0);
      expect(result.validationDays, 7);
      expect(Calibration.fit(matches.skip(1).toList(), strain: false), isNull);
      expect(
        Calibration.fit([...matches, matches.first], strain: false),
        isNull,
      );
      expect(
        Calibration.fit([
          ...matches.take(21),
          for (final m in matches.skip(21))
            (day: m.day, local: m.local, reference: m.local - 1),
        ], strain: false),
        isNull,
      );
      expect(
        Calibration.fit([
          for (final m in matches) (day: m.day, local: 10, reference: 10.75),
        ], strain: true)?.shift,
        0.8,
      );
    },
  );
  test(
    'versioned corrections apply prospectively, excluding unfinished strain',
    () {
      String data(int version) => jsonEncode({
        'version': version,
        for (final k in ['recovery', 'strain'])
          k: {'shift': 1.2, 'through': '2026-01-28'},
      });
      final raw = data(kAlgoVersion);
      expect(
        PersonalDials.forDay('2026-01-28', today: false, source: raw),
        isEmpty,
      );
      expect(PersonalDials.forDay('2026-01-29', today: true, source: raw), {
        'recovery': 1.2,
      });
      expect(PersonalDials.forDay('2026-01-29', today: false, source: raw), {
        'recovery': 1.2,
        'strain': 1.2,
      });
      expect(
        PersonalDials.forDay(
          '2026-01-29',
          today: false,
          source: data(kAlgoVersion - 1),
        ),
        isEmpty,
      );
      expect(
        PersonalDials.forDay('2026-01-29', today: false, source: 'bad'),
        isEmpty,
      );
    },
  );
  test(
    'personal dials label display adjustments and preserve imports and gaps',
    () {
      const shifts = {'recovery': 5.0, 'strain': 1.1, 'sleep': -4.0};
      const d = DayReadings(
        recovery: 63,
        strain: 10.2,
        minutes: 450,
        need: 500,
        shifts: shifts,
      );
      expect(d.scores.map((s) => s.number), ['86', '68', '11.3']);
      expect(d.scores.every((s) => s.note == 'Personal estimate'), isTrue);
      expect(d.recovery, 63);
      const imported = DayReadings(
        recovery: 63,
        exportedRecovery: true,
        performance: 91,
        shifts: shifts,
      );
      expect(imported.scores.map((s) => s.number), ['91', '63', '—']);
      expect(
        const DayReadings(
          provisional: true,
          recovery: 61,
          shifts: shifts,
        ).scores[1].number,
        '61',
      );
    },
  );
  test('scorecard parser checks date, units, range and metric', () {
    const d = '2026-01-01';
    for (final mode in Ranking.values) {
      final s = mode.card(d, 14);
      expect(s, startsWith('Ryme | '));
      expect(mode.parse(s.replaceFirst('Ryme', 'Rhythm'), d), 14);
      expect(mode.parse(s, d), 14);
      expect(mode.parse(s, '2026-01-02'), isNull);
      expect(mode.parse(mode.card(d, -1), d), isNull);
      expect(mode.parse(mode.card(d, 1501), d), isNull);
      expect(mode.parse('$s extra', d), isNull);
    }
    expect(Ranking.strain.parse(Ranking.recovery.card(d, 14), d), isNull);
  });
  for (final width in [320.0, 393.0]) {
    testWidgets('stress zoom and history reset on $width point iPhone', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);
      Widget screen(String day) => MaterialApp(
        home: StressView(
          date: day,
          points: [
            for (int i = 0; i < 50; i++)
              (at: base + i * 300, score: (i % 3).toDouble()),
          ],
          breathe: () {},
        ),
      );
      await tester.pumpWidget(screen('Today'));
      await tester.tap(find.byTooltip('Last 3 hours'));
      await tester.pumpAndSettle();
      expect(find.text('LAST 3 HOURS'), findsOneWidget);
      await tester.tapAt(
        tester.getCenter(find.text('LAST 3 HOURS')) + const Offset(0, 90),
      );
      await tester.pumpAndSettle();
      expect(find.text('Latest'), findsOneWidget);
      await tester.pumpWidget(screen('Yesterday'));
      await tester.pumpAndSettle();
      expect(find.text('RECORDED STRESS'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'Ryme hubs preserve native tabs, Coach and external selection',
    (tester) async {
      final selection = ShellSelection(ShellDomain.today);
      addTearDown(selection.dispose);
      int coaching = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: AppShell(
            builder: (_, d) => Text('domain ${d.name}'),
            selection: selection,
            coach: () => coaching++,
            hub: (index, select) => TextButton(
              onPressed: () => select(ShellDomain.sleep),
              child: Text('hub $index'),
            ),
          ),
        ),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('More');
      selection.revealCurrent();
      await tester.pumpAndSettle();
      expect(find.text('domain today'), findsOneWidget);
      await tap('Health');
      expect(find.text('domain health'), findsOneWidget);
      await tap('Community');
      expect(find.text('hub 2'), findsOneWidget);
      await tap('More');
      await tap('hub 3');
      expect(find.text('domain sleep'), findsOneWidget);
      await tap('More');
      selection.value = ShellDomain.activity;
      await tester.pumpAndSettle();
      expect(find.text('domain activity'), findsOneWidget);
      await tap('Home');
      expect(find.text('domain today'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Coach'));
      await tester.pumpAndSettle();
      expect(coaching, 1);
    },
  );
  test(
    'night schedule uses the wake date and skips stale or misplaced windows',
    () {
      final midnight = localDayStartSec('2026-03-09')!;
      final windows = nightTimings([
        {
          'date': '2026-03-09',
          'onset_ts': midnight - 3600,
          'wake_ts': midnight + 21600,
        },
        {
          'date': '2026-03-08',
          'onset_ts': midnight - 3600,
          'wake_ts': midnight + 21600,
        },
        {'date': '2026-03-07', 'onset_ts': midnight, 'wake_ts': midnight},
        {
          'date': '2026-03-01',
          'onset_ts': midnight - 9 * 86400,
          'wake_ts': midnight - 8 * 86400,
        },
      ], '2026-03-09');
      expect(windows.keys, ['2026-03-09']);
      expect(windows.values.single.wake, midnight + 21600);
    },
  );

  testWidgets('select workout by stored id with overlapping sessions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final extras = await DayExtras.read(_Workouts(), '2026-02-01', null);
    expect(extras.entries.length, 2);
    String? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Dashboard(
            date: 'Today',
            today: true,
            calendar: () {},
            avatar: const SizedBox(),
            device: const SizedBox(),
            open: (_) {},
            workout: (row) => chosen = row['id'],
            data: DayReadings(entries: extras.entries),
          ),
        ),
      ),
    );
    for (final item in extras.entries) {
      final target = find.text(item.name);
      await tester.scrollUntilVisible(target, 160);
      // Clear of the strip of small dials pinned over the top of the list.
      await Scrollable.ensureVisible(tester.element(target), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(chosen, item.session!['id']);
    }
    expect(extras.entries.map((e) => e.session!['id']).toSet(), {
      'alpha',
      'beta',
    });
  });
  testWidgets('schedule and weekly values are readable on a compact phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 754);
    addTearDown(tester.view.reset);
    const week = <TrendDay>[
      (day: '2026-05-06', sleep: null, strain: null, recovery: null),
      (day: '2026-05-07', sleep: 411, strain: 14.3, recovery: 58),
    ];
    final midnight = localDayStartSec(week.last.day)!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              WeekChart(week, const DayReadings().scores[0]),
              NightSchedule(week, {
                '2026-05-07': (onset: midnight - 1800, wake: midnight + 25200),
              }),
            ],
          ),
        ),
      ),
    );
    expect(find.text('23:30'), findsOneWidget);
    expect(find.text('07:00'), findsOneWidget);
    expect(find.text('6:51'), findsOneWidget);
    await tester.tap(find.text('06').first);
    await tester.pumpAndSettle();
    expect(find.text('2026-05-06'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
