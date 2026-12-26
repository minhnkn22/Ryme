import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/rhythm/native.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/face.dart';
import 'package:openstrap_edge/rhythm/dashboard.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';

class _Repo extends LocalRepository {
  final String served;
  _Repo(this.served);
  @override
  Future<Map<String, dynamic>> getDayTimeline(String date) async => {
    'date': served,
    'day_start': 1735689600,
    'hr': [
      {'t': 1735689660, 'v': 78},
    ],
  };
  @override
  Future<Map<String, dynamic>> getDayStress(String date) async => {
    'stress': {'score': 32, 'level': 'low'},
  };
  @override
  Future<Map<String, dynamic>> getDaySleepV2(String date) async => {
    'efficiency': .94,
  };
  @override
  Future<List<int>?> getDayZoneMinutes(String date) async => [5, 7, 9, 2, 1];
}

void main() {
  testWidgets(
    'dark native Home routes stored readings to the same dials as the preview',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(
            body: HomeScreen(
              rhythm: true,
              data: HomeData(
                readiness: Metric(value: 81, confidence: .8),
                strain: Metric(value: 10.5, confidence: .8),
                sleepMin: Metric(value: 450, confidence: .8),
                sleepNeedMin: Metric(value: 500, confidence: .8),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<Dial>(find.byType(Dial)).map((d) => d.score.number),
        ['90', '81', '10.5'],
      );
      expect(tester.takeException(), isNull);
    },
  );
  test('Band check rejects stale, invalid and future readings', () {
    expect(recentBandHr(80, 10000, 12000), 80);
    expect(recentBandHr(80, 10000, 22000), isNull);
    expect(recentBandHr(80, 10000, 9000), isNull);
    expect(recentBandHr(0, 10000, 12000), isNull);
    expect(recentBandHr(75, null, 12000), isNull);
  });
  test('Never label the last complete day as today', () async {
    final old = await DayExtras.read(_Repo('2024-12-31'), '2025-01-01', null);
    expect(old.stress, isNull);
    expect(old.graph.hr, isEmpty);
    final same = await DayExtras.read(_Repo('2025-01-01'), '2025-01-01', null);
    expect(same.stress, 32);
    expect(same.graph.hr[1], 78);
    expect(same.graph.hr[0], isNull);
    expect(
      readingsOf(const HomeData(sleepProvisional: true), same).stress,
      isNull,
    );
    expect(
      readingsOf(const HomeData(heldOverNight: '2024-12-31'), same).stress,
      isNull,
    );
  });
  test('Only a personal target can produce a percentage', () {
    final d = readingsOf(
      const HomeData(sleepMin: Metric(value: 420)),
      const DayExtras(),
    );
    expect(d.scores.first.number, '7:00');
    expect(d.scores.first.fraction, isNull);
    expect(d.scores[1].number, '—');
    expect(d.scores.last.number, '—');
    final e = readingsOf(
      const HomeData(
        sleepMin: Metric(value: 420),
        sleepNeedMin: Metric(value: 525),
        strain: Metric(value: 10.5),
        readiness: Metric(value: 81),
      ),
      const DayExtras(),
    );
    expect(e.scores.map((s) => s.number), ['80', '81', '10.5']);
    expect(e.scores.last.fraction, .5);
    expect(e.stress, isNull);
  });
  for (final width in [320.0, 390.0, 430.0]) {
    testWidgets('Open dials, calendar and journal on $width pt display', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 812);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Destination? action;
      int visits = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Dashboard(
              data: const DayReadings(
                minutes: 450,
                need: 500,
                stress: 42,
                stressLevel: 'moderate',
                strain: 13.6,
                recovery: 83,
                hrv: 68,
                resting: 53,
                respiration: 14.4,
                steps: 15239,
              ),
              date: 'Today',
              today: true,
              calendar: () => visits++,
              avatar: const CircleAvatar(),
              device: const Text('85%'),
              open: (d) => action = d,
            ),
            bottomNavigationBar: RhythmBar(
              index: 0,
              select: (_) {},
              coach: () {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('TODAY'));
      expect(visits, 1);
      for (final s in ['SLEEP', 'RECOVERY', 'STRAIN']) {
        await tester.tap(find.text(s));
        await tester.pumpAndSettle();
        expect(find.byType(Breakdown), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await tester.ensureVisible(find.byTooltip('Add to my day'));
      await tester.tap(find.byTooltip('Add to my day'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write in journal'));
      await tester.pumpAndSettle();
      expect(action, Destination.journal);
      expect(tester.takeException(), isNull);
    });
  }
}
