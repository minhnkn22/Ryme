import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:openstrap_edge/app.dart' show OpenStrapApp;
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/rhythm/native.dart';
import 'package:openstrap_edge/rhythm/compare.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/face.dart';
import 'package:openstrap_edge/rhythm/dashboard.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/theme/theme_switcher.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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

class _Partial extends _Repo {
  _Partial(super.served);
  @override
  Future<Map<String, dynamic>> getDayStress(String date) async =>
      throw StateError('stress unavailable');
}

class _LockedStorage extends FlutterSecureStoragePlatform {
  int reads = 0;
  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    if (key == 'whoop_api_creds') reads++;
    throw PlatformException(code: 'locked');
  }

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => const {};
  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => false;
  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {}
  @override
  Future<void> deleteAll({required Map<String, String> options}) async {}
  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {}
}

void main() {
  // Keep the cold launch in a separate test isolate from the real Home and
  // More routes. WhoopApi.instance serializes reads on a Future bound to
  // the widget test that opened the connection screen, even on read failure.
  testWidgets('WHOOP sync is tried at launch and on every resume, not after', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    // Resume also checks last night's data through the local store.
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = Directory.systemTemp.createTempSync('rhythm_launch_');
    final name = LocalDb.dbName;
    LocalDb.dbName = dir.uri.resolve('launch.db').toFilePath();
    addTearDown(() async {
      await LocalDb.close();
      LocalDb.dbName = name;
      dir.deleteSync(recursive: true);
    });
    await t.runAsync(() => LocalDb.instance);
    // Storage that is still locked: nothing loads, so every attempt reads it.
    final storage = _LockedStorage();
    final before = FlutterSecureStoragePlatform.instance;
    FlutterSecureStoragePlatform.instance = storage;
    addTearDown(() => FlutterSecureStoragePlatform.instance = before);
    final app = AppState.forTesting();
    final coach = CoachConfig();
    addTearDown(app.dispose);
    addTearDown(coach.dispose);
    await t.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<CoachConfig>.value(value: coach),
          ChangeNotifierProvider<ThemeController>(
            create: (_) =>
                ThemeController.seed(AppThemeChoice.dark, Brightness.dark),
          ),
          ChangeNotifierProvider<LocaleController>(
            create: (_) => LocaleController.seed(null),
          ),
          ChangeNotifierProvider<UnitsController>(
            create: (_) => UnitsController.seed(UnitSystem.metric),
          ),
          ChangeNotifierProvider<ClockFormatController>(
            create: (_) => ClockFormatController.seed(ClockFormat.h24),
          ),
        ],
        child: const OpenStrapApp(),
      ),
    );
    themeSwitchKey.currentState!.run(() {});
    await t.pump(const Duration(milliseconds: 500));
    expect(storage.reads, 1);

    void move(List<AppLifecycleState> states) =>
        states.forEach(t.binding.handleAppLifecycleStateChanged);
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    const back = [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ];
    move(away);
    await t.pump();
    expect(storage.reads, 1);
    move(back);
    await t.pump(const Duration(milliseconds: 500));
    expect(storage.reads, 2);

    await t.pumpWidget(const SizedBox());
    move(away);
    move(back);
    await t.pump();
    expect(storage.reads, 2);
  });

  test('cards and the frosted bar keep their text well above AA', () {
    double contrast(Color a, Color b) {
      final (x, y) = (a.computeLuminance(), b.computeLuminance());
      return (math.max(x, y) + .05) / (math.min(x, y) + .05);
    }

    // Both ends of the bar's frost, laid over the darkest and the lightest
    // surface that scrolls beneath it.
    for (final under in [sheet, tile]) {
      for (final frost in const [Color(0xbd1c252b), Color(0xd113191e)]) {
        final glass = Color.alphaBlend(frost, under);
        expect(contrast(subtle, glass), greaterThan(7), reason: '$under');
        expect(contrast(white, glass), greaterThan(12), reason: '$under');
      }
    }
    expect(contrast(subtle, tile), greaterThan(7));
    expect(contrast(white, tile), greaterThan(12));
    // The rim is visible but never louder than the card's text.
    expect(contrast(hairline, tile), greaterThan(1.2));
    expect(contrast(hairline, tile), lessThan(contrast(subtle, tile)));
  });
  testWidgets('comparison shows real pairs and distinguishes missing scores', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 812);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: ComparisonResults(
              ScoreReport(2, [
                Difference(Measure.recovery, [
                  (day: '2026-03-06', local: 55, reference: 62),
                ]),
                Difference(Measure.strain, []),
              ]),
            ),
          ),
        ),
      ),
    );
    expect(find.text('0/1 equal  •  7.0 pts apart'), findsOneWidget);
    expect(find.text('No paired readings'), findsOneWidget);
    await tester.tap(find.text('Recovery'));
    await tester.pumpAndSettle();
    expect(find.text('2026-03-06'), findsOneWidget);
    expect(find.text('55'), findsOneWidget);
    expect(find.text('62'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Recovery ring uses the published cutoffs for the displayed number', () {
    for (final (value, expected) in [
      (0, red),
      (33, red),
      (34, amber),
      (58, amber),
      (66, amber),
      (67, green),
      (100, green),
    ]) {
      expect(DayReadings(recovery: value).scores[1].color, expected);
    }
  });
  test(
    'a missing optional stream leaves the timeline and zones intact',
    () async {
      final d = await DayExtras.read(
        _Partial('2026-03-06'),
        '2026-03-06',
        null,
      );
      expect(d.stress, isNull);
      expect(d.efficiency, .94);
      expect(d.zones, [5, 7, 9, 2, 1]);
      expect(d.graph.hr[1], 78);
    },
  );
  test('show measured vitals with eligible ranges and separate skin units', () {
    const home = HomeData(
      hrv: Metric(value: 80),
      rhr: Metric(value: 55),
      resp: Metric(value: 14.5),
      skinTemp: {'value': 0.45, 'dev_c': 0.2},
      baselines: {
        'hrv': {'baseline': 60, 'spread': 5, 'n_valid': 14},
        'resting_hr': {'baseline': 60, 'spread': 5, 'n_valid': 13},
        'resp': {'baseline': 14, 'spread': 1, 'n_valid': 15},
      },
    );
    final d = readingsOf(home, const DayExtras(oxygen: 98));
    expect(d.measured, 5);
    expect(d.temperature, '+0.2 °C');
    expect(d.comparisons.map((c) => c?.direction), [1, null, 0, null, null]);
    expect(d.assessed, 2);
    expect(d.monitorSummary, contains('1/2 assessed within range'));
    expect(
      readingsOf(const HomeData(), const DayExtras()).vitals.map((v) => v.$3),
      everyElement('—'),
    );
    expect(
      readingsOf(
        const HomeData(skinTemp: {'provisional': true, 'value': 1.2}),
        const DayExtras(oxygen: 101),
      ).measured,
      0,
    );
  });
  test('a held night cannot donate export scores, oxygen or skin to today', () {
    final d = readingsOf(
      const HomeData(
        heldOverNight: '2026-03-05',
        whoopExport: {
          'whoop_performance_pct': 76,
          'whoop_skin_c': 33,
          'spo2': 98,
        },
      ),
      const DayExtras(oxygen: 98),
    );
    expect(d.measured, 0);
    expect(d.scores.first.number, '—');
    expect(d.scores.first.note, isNot('WHOOP export'));
  });
  test('zero Sleep Performance survives without a synthetic target', () {
    final d = readingsOf(
      const HomeData(whoopExport: {'whoop_performance_pct': 0}),
      const DayExtras(),
    );
    expect(d.scores.first.number, '0');
    expect(d.scores.first.fraction, 0);
    expect(d.sleep, isNull);
  });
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
        if (s == 'RECOVERY') {
          await tester.drag(find.byType(PageView), Offset(-width * .8, 0));
          await tester.pumpAndSettle();
          expect(
            tester.widget<Breakdown>(find.byType(Breakdown)).score.route,
            Destination.strain,
          );
        }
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
