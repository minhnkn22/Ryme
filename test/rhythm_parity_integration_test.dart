// Slice W: the engines and views of the WHOOP parity programme, wired together.
// WHOOP history in (ZIP and API) → seeded Recovery on the dial → native
// takeover, the rules that keep two corrections off one dial, and the Home and
// Health screens inside the real dark shell. Every value here is synthetic.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:openstrap_analytics/onehz.dart' as ana;
import 'package:openstrap_edge/app.dart' show OpenStrapApp;
import 'package:openstrap_edge/coach/coach_config.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart'
    show kAlgoVersion;
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/journal_fields.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/integrations/whoop_api.dart' show WhoopApi;
import 'package:openstrap_edge/l10n/app_localizations.dart';
import 'package:openstrap_edge/models/metric.dart';
import 'package:openstrap_edge/rhythm/dashboard.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/face.dart';
import 'package:openstrap_edge/rhythm/healthspan_view.dart';
import 'package:openstrap_edge/rhythm/hubs.dart';
import 'package:openstrap_edge/rhythm/journal_impact_view.dart';
import 'package:openstrap_edge/rhythm/model_settings.dart';
import 'package:openstrap_edge/rhythm/band_model.dart';
import 'package:openstrap_edge/rhythm/muscular_copy.dart';
import 'package:openstrap_edge/rhythm/muscular_load.dart';
import 'package:openstrap_edge/rhythm/native.dart';
import 'package:openstrap_edge/rhythm/parity_copy.dart';
import 'package:openstrap_edge/rhythm/seed.dart';
import 'package:openstrap_edge/rhythm/seed_copy.dart';
import 'package:openstrap_edge/rhythm/seed_view.dart';
import 'package:openstrap_edge/rhythm/sleep_coach_view.dart';
import 'package:openstrap_edge/rhythm/strength_view.dart';
import 'package:openstrap_edge/rhythm/stress.dart';
import 'package:openstrap_edge/rhythm/stress_day.dart';
import 'package:openstrap_edge/rhythm/whoop_connect.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/clock_format.dart';
import 'package:openstrap_edge/state/locale_controller.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/state/units_controller.dart';
import 'package:openstrap_edge/state/vitals_only.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:openstrap_edge/theme/theme_controller.dart';
import 'package:openstrap_edge/theme/theme_switcher.dart';
import 'package:openstrap_edge/ui2/activity/summary.dart'
    show LoggedSet, strengthSetsToRows;
import 'package:openstrap_edge/ui2/screens/health_screen.dart'
    show HealthScreen;
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:openstrap_edge/ui2/sleep_ring_model.dart';
import 'package:openstrap_edge/ui2/theme.dart' show buildTheme;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/live_guide_harness.dart';

const _day = '2026-04-15';

String _two(int n) => n.toString().padLeft(2, '0');
String _stamp(DateTime d) =>
    '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}:00';
String _zone(DateTime d) {
  final m = d.timeZoneOffset.inMinutes;
  return '${m < 0 ? '-' : '+'}${_two(m.abs() ~/ 60)}:${_two(m.abs() % 60)}';
}

DateTime _at(int epoch) => DateTime.fromMillisecondsSinceEpoch(epoch * 1000);
({int onset, int wake}) _night(String day) {
  final midnight = localDayStartSec(day)!;
  return (onset: midnight - 3600, wake: midnight + 7 * 3600);
}

// Varied, so every input has a usable spread.
double _hrv(int i) => 58.0 + const [-7, 4, -3, 6, -5, 2, 8, -6][i % 8];
double _rhr(int i) => 56.0 + const [-3, 2, -1, 3, -2, 1, 4, -2][i % 8];
double _resp(int i) => 14.5 + const [-.7, .5, -.3, .8, -.5, .2, .6, -.4][i % 8];

/// A WHOOP export of the [count] nights before [_day].
File _zip(Directory dir, int count) {
  final cycles = StringBuffer(
    'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,'
    'Resting heart rate (bpm),Heart rate variability (ms),Day Strain,'
    'Sleep onset,Wake onset\n',
  );
  final sleeps = StringBuffer(
    'Cycle start time,Cycle end time,Cycle timezone,Sleep onset,Wake onset,'
    'Sleep performance %,Respiratory rate (rpm),Asleep duration (min),'
    'In bed duration (min),Sleep efficiency %,Nap\n',
  );
  for (int i = count; i >= 1; i--) {
    final n = _night(dayLabelBefore(_day, i)!);
    final on = _stamp(_at(n.onset)), off = _stamp(_at(n.wake));
    final cycle =
        '$on,${_stamp(_at(n.onset + 86400))},UTC${_zone(_at(n.onset))}';
    cycles.writeln('$cycle,61,${_rhr(i)},${_hrv(i)},9.5,$on,$off');
    sleeps.writeln('$cycle,$on,$off,80,${_resp(i)},430,480,90,false');
  }
  final archive = Archive();
  for (final (name, text) in [
    ('physiological_cycles.csv', '$cycles'),
    ('sleeps.csv', '$sleeps'),
  ]) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }
  return File(p.join(dir.path, 'export.zip'))
    ..writeAsBytesSync(ZipEncoder().encode(archive));
}

/// The same nights as the WHOOP Developer API returns them.
WhoopApiMappedBatch _api(int count) {
  String iso(int epoch) => _at(epoch).toUtc().toIso8601String();
  final days = [
    for (int i = count; i >= 1; i--)
      (i: i, n: _night(dayLabelBefore(_day, i)!)),
  ];
  return WhoopImporter.mapApiRecords(
    cycles: [
      for (final d in days)
        {
          'id': 500 + d.i,
          'user_id': 7,
          'start': iso(d.n.onset),
          'end': iso(d.n.onset + 86400),
          'timezone_offset': _zone(_at(d.n.onset)),
          'score_state': 'SCORED',
          'score': {'strain': 9.5, 'kilojoule': 8000},
        },
    ],
    recoveries: [
      for (final d in days)
        {
          'cycle_id': 500 + d.i,
          'sleep_id': 'sl-${d.i}',
          'user_id': 7,
          'score_state': 'SCORED',
          'score': {
            'user_calibrating': false,
            'recovery_score': 61,
            'resting_heart_rate': _rhr(d.i),
            'hrv_rmssd_milli': _hrv(d.i),
          },
        },
    ],
    sleeps: [
      for (final d in days)
        {
          'id': 'sl-${d.i}',
          'cycle_id': 500 + d.i,
          'user_id': 7,
          'start': iso(d.n.onset),
          'end': iso(d.n.wake),
          'timezone_offset': _zone(_at(d.n.onset)),
          'nap': false,
          'score_state': 'SCORED',
          'score': {
            'stage_summary': {
              'total_in_bed_time_milli': 480 * 60000,
              'total_awake_time_milli': 50 * 60000,
              'total_no_data_time_milli': 0,
              'total_light_sleep_time_milli': 250 * 60000,
              'total_slow_wave_sleep_time_milli': 90 * 60000,
              'total_rem_sleep_time_milli': 90 * 60000,
            },
            'respiratory_rate': _resp(d.i),
            'sleep_performance_percentage': 80,
            'sleep_efficiency_percentage': 90,
          },
        },
    ],
    workouts: const [],
  );
}

const _diag = {
  'hrv': {'value': true, 'baseline_n': 0},
  'rhr': {'value': true, 'baseline_n': 0},
  'resp': {'value': true, 'baseline_n': 0},
  'temp': {'value': false, 'baseline_n': 0, 'settled_frac': null},
  'note': 'need_baseline:have=0,need=14',
};

Future<void> _putNight(
  String day, {
  required double lnHrv,
  required double rhr,
  required double resp,
  double? readiness,
}) async {
  final n = _night(day);
  final scalars = {
    'ln_rmssd': lnHrv,
    'rhr': rhr,
    'resp_rate': resp,
    'readiness': ?readiness,
  };
  await LocalDb.putDayResult(
    dayId: day,
    algoVersion: kAlgoVersion,
    payloadJson: jsonEncode({
      'date': day,
      'scalars': scalars,
      if (readiness == null)
        'clinical': {
          'readiness_composite': ana.readinessComposite([
            ana.hrvInput(lnHrv, const []),
            ana.rhrInput(rhr, const []),
            ana.respInput(resp, const []),
          ], compositeZHistory: const []).toJson((v) => v.toJson()),
        },
      'sleep': {
        'window': {
          'value': {'onset_ms': n.onset * 1000, 'offset_ms': n.wake * 1000},
        },
      },
      if (readiness == null) 'readiness_absent_diag': _diag,
    }),
    windowJson: jsonEncode({
      'onset_ms': n.onset * 1000,
      'offset_ms': n.wake * 1000,
    }),
    finalized: true,
    rhr: rhr,
    readiness: readiness,
    source: 'band',
    deviceFamily: 'gen4',
    coverageDevices: '',
    series: scalars.map((k, v) => MapEntry(k, v)),
  );
}

HomeData _home({
  String day = _day,
  num? readiness,
  num? strain = 9.4,
  Map<String, num>? whoopExport,
}) => HomeData(
  dayId: day,
  readiness: readiness == null
      ? const Metric(note: 'need_baseline:have=0,need=14')
      : Metric(value: readiness),
  absentDiag: readiness == null ? _diag : null,
  strain: Metric(value: strain),
  strainTarget: const {'value': 12.0},
  whoopExport: whoopExport,
);

/// What a dial draws, for exact before/after comparison.
List<Object?> _dial(Score s) => [
  s.number,
  s.unit,
  s.fraction,
  s.color,
  s.note,
  s.explanation,
  s.stats,
];

SeedRecovery _seed({String day = _day, double score = 64}) => (
  day: day,
  score: score,
  nativeNights: 3,
  inputs: const [],
  drivers: const [],
);

Future<void> _freshStore(Directory dir, String name) async {
  await LocalDb.close();
  LocalDb.dbName = p.join(dir.path, '$name.db');
  await LocalDb.instance;
}

final _shownDay = _sample();

/// A day with something in every section.
DayReadings _sample({bool vitalsOnly = false, List<Comparison?>? comparisons}) {
  final now = todayLabel();
  final week = [
    for (int n = 6; n >= 0; n--)
      (
        day: dayLabelBefore(now, n)!,
        sleep: 400 + n * 7,
        recovery: n == 0 ? null : 50 + n * 4,
        strain: 8.0 + n,
      ),
  ];
  return DayReadings(
    vitalsOnly: vitalsOnly,
    seed: (
      score: 64,
      note: kSeedDialNote,
      explanation: kSeedEstimateDisclosure,
    ),
    seedTag: kSeedEstimateLabel,
    weekSeeds: {now: 64},
    muscularPoints: 20,
    blended: blendedStrain(9.4, 20),
    minutes: 438,
    need: 480,
    strain: 9.4,
    target: 12,
    hrv: 61,
    resting: 54,
    respiration: 14.6,
    oxygen: 97,
    temperature: '+0.2 °C',
    steps: 12345,
    energy: 640,
    bedtime: '10:45 pm',
    zones: const [40, 25, 12, 9, 3],
    stages: const SleepStageMin(deep: 80, rem: 95, light: 263, awake: 31),
    efficiency: .93,
    strengthMin: 48,
    week: week,
    journalDays: {week.first.day, now},
    comparisons:
        comparisons ??
        const [
          (range: '52–70', direction: 0),
          (range: '50–58', direction: 1),
          (range: '13.9–15.2', direction: 0),
          null,
          (range: '', direction: 0),
        ],
  );
}

Widget _dashboard(
  DayReadings data, {
  bool today = true,
  void Function(Destination)? open,
  void Function(String)? journalDay,
  VoidCallback? insights,
  VoidCallback? connect,
  ScoreSlot? badge,
  ScoreSlot? details,
}) => Scaffold(
  body: Dashboard(
    data: data,
    date: 'Today',
    today: today,
    calendar: () {},
    avatar: const CircleAvatar(),
    device: const Text('80%'),
    alarm: (time: '6:30 am', status: ParityCopy.alarmOn, on: true),
    open: open ?? (_) {},
    journalDay: journalDay,
    insights: insights,
    connect: connect,
    badge: badge,
    details: details,
  ),
);

Widget _app(Widget home, {double scale = 1}) => MaterialApp(
  theme: buildTheme(Brightness.dark),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale), disableAnimations: true),
    child: child!,
  ),
  home: home,
);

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

void _surface(WidgetTester t, Size size) {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(t.view.reset);
}

Future<void> _reveal(WidgetTester t, Finder target) async {
  await t.scrollUntilVisible(
    target,
    180,
    scrollable: find.byType(Scrollable).hitTestable().first,
  );
  await Scrollable.ensureVisible(t.element(target), alignment: .5);
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late Directory dir;

  // Real glyph widths: the test font is square and overflows rows that fit.
  setUpAll(() async {
    for (final family in const ['Manrope', '.SF Pro Text']) {
      final loader = FontLoader(family);
      for (final w in const [400, 500, 600, 700, 800]) {
        final bytes = File(
          'assets/fonts/Manrope/Manrope-$w.ttf',
        ).readAsBytesSync();
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
      }
      await loader.load();
    }
  });

  setUp(() async {
    ResetGate.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await Prefs.ensureLoaded();
    await Prefs.setRymeSeedEnabled(true);
    Prefs.setBool(Prefs.vitalsOnly, false);
    dir = Directory.systemTemp.createTempSync('rhythm_wiring_');
    await _freshStore(dir, 'store');
  });
  tearDown(() async {
    ResetGate.resetForTest();
    await LocalDb.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('WHOOP history to the Recovery dial', () {
    test(
      'a ZIP import seeds the first night, then native takes over',
      () async {
        final result = await WhoopImporter.importFiles([_zip(dir, 16).path]);
        expect(result.days, 16);
        expect(await LocalDb.rymeWhoopRef(), hasLength(16));
        await _putNight(_day, lnHrv: 4.1, rhr: 54, resp: 14.2);

        final seed = await readSeedRecovery(
          _day,
          home: _home(),
          vitalsOnly: false,
        );
        expect(seed, isNotNull);
        final shown = readingsOf(_home(), const DayExtras(), seed: seed);
        final dial = shown.scores[1];
        expect(shown.seeded, isTrue);
        expect(dial.number, figure(seed!.score));
        expect(dial.note, kSeedDialNote);
        expect(dial.explanation, kSeedEstimateDisclosure);
        // The estimate is a drawing, never a reading.
        expect(shown.recovery, isNull);

        final published = await SeedStore.published(
          dayLabelBefore(_day, 6)!,
          dayLabelBefore(_day, -1)!,
        );
        expect(published.keys, [_day]);
        expect(await LocalDb.metricSeries('readiness', from: _day), isEmpty);

        // The band's own score lands for the same night.
        await _putNight(_day, lnHrv: 4.1, rhr: 54, resp: 14.2, readiness: 71);
        expect(
          await readSeedRecovery(
            _day,
            home: _home(readiness: 71),
            vitalsOnly: false,
          ),
          isNull,
        );
        expect(
          await SeedStore.published(
            dayLabelBefore(_day, 6)!,
            dayLabelBefore(_day, -1)!,
          ),
          isEmpty,
        );
        // Even a seed still in memory cannot cover it.
        final native = readingsOf(
          _home(readiness: 71),
          const DayExtras(),
          seed: seed,
        );
        expect(native.seeded, isFalse);
        expect(
          _dial(native.scores[1]),
          _dial(readingsOf(_home(readiness: 71), const DayExtras()).scores[1]),
        );
      },
    );

    test('API nights that overlap measured ones align by pairs', () async {
      for (int i = 6; i >= 1; i--) {
        await _putNight(
          dayLabelBefore(_day, i)!,
          lnHrv: 4.1 + .02 * (i % 3),
          rhr: _rhr(i) - 2,
          resp: _resp(i) + .1,
        );
      }
      await _putNight(_day, lnHrv: 4.1, rhr: 54, resp: 14.2);
      final batch = _api(16);
      await WhoopImporter.importRecords(
        days: batch.days,
        workouts: batch.workouts,
        channel: 'api',
        guard: (
          generation: ResetGate.generation,
          identity: await LocalDb.storeIdentity(),
        ),
        stillConnected: () => true,
      );
      // Measured days keep their own row; only the reference is added.
      final kept = await LocalDb.dayResult(dayLabelBefore(_day, 2)!);
      expect(LocalDb.isMeasuredDayRow(kept!), isTrue);

      final seed = await readSeedRecovery(
        _day,
        home: _home(),
        vitalsOnly: false,
      );
      expect(seed, isNotNull);
      expect(seed!.nativeNights, 7);
      final rhr = seed.inputs.singleWhere((i) => i.label == 'RHR');
      expect(rhr.offsetSource, 'paired');
      expect(rhr.offset, closeTo(-2, 1e-6));
      expect(readingsOf(_home(), const DayExtras(), seed: seed).seeded, isTrue);
    });

    test('a seed is refused off its day, when imported, held or hidden', () {
      bool seeded(HomeData home, {SeedRecovery? seed, bool vitals = false}) =>
          readingsOf(
            home,
            const DayExtras(),
            seed: seed ?? _seed(),
            vitalsOnly: vitals,
          ).seeded;
      expect(seeded(_home()), isTrue);
      expect(
        seeded(_home(), seed: _seed(day: dayLabelBefore(_day, 1)!)),
        isFalse,
      );
      expect(seeded(_home(whoopExport: const {'readiness': 55})), isFalse);
      expect(
        seeded(const HomeData(dayId: _day, recoveryState: 'night_in_progress')),
        isFalse,
      );
      expect(seeded(_home(), vitals: true), isFalse);
      expect(seeded(const HomeData(
        dayId: _day,
        readiness: Metric(note: 'unstable_baseline:z=7,cap=5'),
      )), isFalse);
    });
  });

  group('overlays never stack', () {
    test('switching each overlay off restores the native dials exactly', () {
      final plain = readingsOf(_home(), const DayExtras());
      final both = readingsOf(
        _home(),
        const DayExtras(),
        seed: _seed(),
        muscularPoints: 20,
      );
      expect(both.scores[1].note, kSeedDialNote);
      expect(both.scores[2].note, kStrainIncludesMuscularNote);
      expect(both.scores[2].number, figure(blendedStrain(9.4, 20), 1));

      final noSeed = readingsOf(_home(), const DayExtras(), muscularPoints: 20);
      expect(_dial(noSeed.scores[1]), _dial(plain.scores[1]));
      final noLifting = readingsOf(_home(), const DayExtras(), seed: _seed());
      expect(_dial(noLifting.scores[2]), _dial(plain.scores[2]));
      // Sleep is never touched by either.
      expect(_dial(both.scores[0]), _dial(plain.scores[0]));
      // Nothing lifted is exactly the cardio dial, with no badge.
      expect(
        _dial(
          readingsOf(_home(), const DayExtras(), muscularPoints: 0).scores[2],
        ),
        _dial(plain.scores[2]),
      );
    });

    test('exports, open models and personal shifts each block the blend', () {
      final export = readingsOf(
        _home(whoopExport: const {'strain': 9.4}),
        const DayExtras(),
        muscularPoints: 20,
      );
      expect(export.strainBlends, isFalse);
      expect(export.scores[2].note, 'WHOOP export');
      expect(export.scores[2].number, '9.4');

      // Imported, but the shown Strain is not the exported one.
      final other = readingsOf(
        _home(whoopExport: const {'readiness': 50}),
        const DayExtras(),
        muscularPoints: 20,
      );
      expect(other.strainBlends, isFalse);

      final shifted = readingsOf(
        _home(),
        const DayExtras(),
        shifts: const {'strain': 1.5},
        muscularPoints: 20,
      );
      expect(shifted.strainBlends, isFalse);
      expect(shifted.scores[2].number, '10.9');
      expect(shifted.scores[2].note, 'Personal estimate');

      final modelled = DayReadings(
        strain: 9.4,
        openScores: const {'strain': 11.2},
        muscularPoints: 20,
        blended: blendedStrain(9.4, 20),
      );
      expect(modelled.strainBlends, isFalse);
      expect(modelled.scores[2].number, '11.2');
    });

    test('targets compare with cardio strain only', () {
      const points = 60.0;
      expect(blendedStrain(11.5, points)! > 12, isTrue);
      final d = readingsOf(
        _home(readiness: 70, strain: 11.5),
        const DayExtras(),
        muscularPoints: points,
      );
      expect(d.strain, 11.5);
      expect(d.heading, isNot('Strain target reached'));
      final met = readingsOf(
        _home(readiness: 70, strain: 12.4),
        const DayExtras(),
        muscularPoints: points,
      );
      expect(met.heading, 'Strain target reached');
      expect(met.summary, contains('12.4'));
      expect(met.summary, isNot(contains(met.scores[2].number)));
    });

    test('Vitals only hides the seed, the week seeds and the blend', () {
      final d = readingsOf(
        _home(),
        const DayExtras(weekSeeds: {_day: 64}),
        seed: _seed(),
        muscularPoints: 20,
        vitalsOnly: true,
      );
      final plain = readingsOf(_home(), const DayExtras());
      expect(d.seed, isNull);
      expect(d.weekSeeds, isEmpty);
      expect(d.muscularPoints, isNull);
      expect(_dial(d.scores[1]), _dial(plain.scores[1]));
      expect(_dial(d.scores[2]), _dial(plain.scores[2]));
    });

    test('model settings and projection arguments keep working', () {
      final d = readingsOf(
        _home(readiness: 70),
        const DayExtras(),
        settings: const ModelSettings(),
        projection: null as Projection?,
        today: true,
      );
      expect(d.scores[1].number, '70');
    });
  });

  group('Health Monitor', () {
    HomeData home({bool provisional = false}) => HomeData(
      dayId: _day,
      readiness: const Metric(value: 70),
      hrv: const Metric(value: 64),
      rhr: const Metric(value: 55),
      resp: const Metric(value: 14.5),
      hrvProvisional: provisional,
      skinTemp: const {'value': 1.9, 'dev_c': .6},
      baselines: const {
        'hrv': {'baseline': 60, 'spread': 5, 'n_valid': 14},
        'resting_hr': {'baseline': 56, 'spread': 3, 'n_valid': 20},
        'resp': {'baseline': 14, 'spread': 1, 'n_valid': 15},
        'skin_temp': {
          'baseline': 900,
          'spread': 8,
          'n_valid': 20,
          'value': 930,
        },
      },
    );
    final prior = [for (int i = 0; i < 20; i++) 96.0 + i % 3];

    test('all five are judged against the person’s own range', () {
      final d = readingsOf(home(), DayExtras(oxygen: 97, oxygenPrior: prior));
      expect(d.monitor.map((m) => m.label), [
        ParityCopy.colResp,
        ParityCopy.colSpo2,
        ParityCopy.colRhr,
        ParityCopy.colHrv,
        ParityCopy.colTemp,
      ]);
      expect(d.monitor.map((m) => m.direction), [0, 0, 0, 0, 1]);
      expect(d.monitorSummary, '4/5 metrics within range');
      // The raw sensor edges must not be presented as a temperature.
      expect(d.comparisons.last!.range, isEmpty);
    });

    test('missing ranges shrink the denominator and are named', () {
      final d = readingsOf(
        home(provisional: true),
        DayExtras(oxygen: 97, oxygenPrior: prior.take(5).toList()),
      );
      expect(d.monitor.map((m) => m.direction), [0, null, 0, null, 1]);
      expect(
        d.monitorSummary,
        '2/3 assessed within range · Unavailable: '
        '${ParityCopy.colSpo2}, ${ParityCopy.colHrv}',
      );
      expect(
        readingsOf(const HomeData(), const DayExtras()).monitorSummary,
        'No personal ranges available yet',
      );
    });
  });

  test('Home uses only completed, unmasked points from the monitor', () {
    final start = localDayStartSec(_day)!;
    DayReadings home(bool masked) => readingsOf(
      _home(),
      DayExtras(
        stressDay: buildStressDay(
          day: _day,
          start: start,
          end: start + 600,
          throughTs: start + 300,
          rawScores: const [15, 25],
          motionFlags: [masked, false],
          isFinal: false,
        ),
      ),
    );
    expect(home(false).recentStress?.score, 1.5);
    expect(home(true).recentStress, isNull);
  });

  test('journal circles come from saved dates, amounts included', () async {
    final repo = LocalRepositoryImpl(getProfileMap: () => const {});
    await repo.postJournal(_day, const ['late meal'], '');
    await repo.postJournal(dayLabelBefore(_day, 2)!, const [], '  ');
    await repo.postJournalMetrics(dayLabelBefore(_day, 4)!, const {
      'caffeine': JournalMetricValue(2),
    });
    await _putNight(_day, lnHrv: 4.1, rhr: 54, resp: 14.2);
    final extra = await DayExtras.read(repo, _day, null);
    expect(extra.journalDays, {_day, dayLabelBefore(_day, 4)});
  });

  test('awake spans follow the points and stay inside the night', () {
    expect(
      awakeSpansOf(
        const [
          {'t': 50, 'stage': 'awake'},
          {'t': 120, 'stage': 'light'},
          {'t': 200, 'stage': 'wake'},
          {'t': 230, 'stage': 'awake'},
          {'t': 260, 'stage': 'rem'},
          {'t': 300, 'stage': 'rem'},
        ],
        (onset: 100, wake: 300),
      ),
      [(start: 100, end: 120), (start: 200, end: 260)],
    );
    expect(awakeSpansOf(null, (onset: 1, wake: 2)), isEmpty);
  });

  group('Home controls', () {
    testWidgets('every control opens its own destination', (t) async {
      _surface(t, const Size(402, 874));
      final opened = <Destination>[];
      final dates = <String>[];
      var insights = 0;
      await t.pumpWidget(
        _app(
          _dashboard(
            _shownDay,
            open: opened.add,
            journalDay: dates.add,
            insights: () => insights++,
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await _reveal(t, f);
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap(find.text(ParityCopy.healthMonitorTitle));
      await tap(find.text(ParityCopy.stressMonitorTitle));
      await tap(find.text(ParityCopy.dailyOutlook));
      await tap(find.text(ParityCopy.addActivity));
      await tap(find.text(ParityCopy.startActivity));
      await tap(find.text(ParityCopy.editAlarm));
      await tap(find.text(ParityCopy.behaviorInsights));
      expect(opened, [
        Destination.health,
        Destination.stress,
        Destination.plan,
        Destination.log,
        Destination.start,
        Destination.alarm,
      ]);
      expect(insights, 1);
      expect(find.text('6:30 am'), findsOneWidget);
      // Two saved days are ticked; an empty one opens that exact date.
      expect(find.byIcon(Icons.check), findsNWidgets(2));
      await tap(find.bySemanticsLabel(_shownDay.week[3].day));
      expect(dates, [_shownDay.week[3].day]);
    });

    testWidgets('a past date shows no plan, alarm or quick add', (t) async {
      _surface(t, const Size(402, 2600));
      await t.pumpWidget(_app(_dashboard(_shownDay, today: false)));
      for (final text in [
        ParityCopy.tonightsSleep,
        ParityCopy.recommendedBedtime,
        ParityCopy.editAlarm,
        ParityCopy.dailyOutlook,
        ParityCopy.addActivity,
        ParityCopy.startActivity,
        '10:45 pm',
        '6:30 am',
      ]) {
        expect(find.text(text), findsNothing, reason: text);
      }
      expect(find.text(ParityCopy.dayActivities), findsOneWidget);
      expect(find.text(ParityCopy.myJournal), findsOneWidget);
    });

    testWidgets('small dials pin on scroll and label both estimates', (
      t,
    ) async {
      _surface(t, const Size(390, 844));
      await t.pumpWidget(_app(_dashboard(_shownDay)));
      expect(find.byType(MiniRings), findsNothing);
      await t.drag(find.byType(Dashboard), const Offset(0, -700));
      await t.pumpAndSettle();
      expect(find.byType(MiniRings), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(MiniRings),
          matching: find.text(kSeedEstimateLabel),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(MiniRings),
          matching: find.text(ParityCopy.inclMuscular),
        ),
        findsOneWidget,
      );
      await t.tap(
        find.descendant(
          of: find.byType(MiniRings),
          matching: find.text(ParityCopy.ringStrain),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(Breakdown), findsOneWidget);
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      await t.drag(find.byType(Dashboard), const Offset(0, 1400));
      await t.pumpAndSettle();
      expect(find.byType(MiniRings), findsNothing);
    });

    testWidgets('an open breakdown follows an overlay being switched off', (
      t,
    ) async {
      _surface(t, const Size(390, 844));
      await t.pumpWidget(
        _app(_dashboard(readingsOf(_home(), const DayExtras(), seed: _seed()))),
      );
      await t.tap(find.text(ParityCopy.ringRecovery));
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(Breakdown),
          matching: find.text('64%', findRichText: true),
        ),
        findsWidgets,
      );
      await t.pumpWidget(
        _app(_dashboard(readingsOf(_home(), const DayExtras()))),
      );
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(Breakdown),
          matching: find.text('64%', findRichText: true),
        ),
        findsNothing,
      );
      expect(find.byType(Breakdown), findsOneWidget);
    });
  });

  group('Home calibration WHOOP CTA', () {
    final cta = [
      ParityCopy.skipCalibrationTitle,
      ParityCopy.skipCalibrationBody,
      ParityCopy.skipCalibrationAction,
    ];
    DayReadings calibrating() => readingsOf(_home(), const DayExtras());

    testWidgets('a calibrating day offers WHOOP history, verbatim', (t) async {
      _surface(t, const Size(402, 874));
      final opened = <Destination>[];
      var connects = 0;
      final data = calibrating();
      expect(data.scores[1].note, 'Calibrating');
      expect(data.seeded, isFalse);
      await t.pumpWidget(
        _app(_dashboard(data, open: opened.add, connect: () => connects++)),
      );
      for (final text in cta) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await t.tap(find.text(ParityCopy.skipCalibrationAction));
      await t.pumpAndSettle();
      expect(connects, 1);
      // The button is its own target, not the card's plan tap.
      expect(opened, isEmpty);
      // The rest of the card still opens the plan.
      await t.tap(find.text(data.heading));
      await t.pumpAndSettle();
      expect(opened, [Destination.plan]);
    });

    testWidgets('the CTA opens the WHOOP connect screen', (t) async {
      _surface(t, const Size(402, 874));
      await t.pumpWidget(
        _app(
          Builder(
            builder: (c) => _dashboard(
              calibrating(),
              connect: () => Navigator.of(c).push(
                MaterialPageRoute<void>(
                  // Its own client: the shared one must not be first made
                  // inside this test's zone (see the last group below).
                  builder: (_) =>
                      WhoopConnectScreen(api: WhoopApi(), loadOnOpen: false),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text(ParityCopy.skipCalibrationAction));
      await t.pumpAndSettle();
      expect(find.byType(WhoopConnectScreen), findsOneWidget);
    });

    testWidgets('gone once seeded, native, exported, past, held or hidden', (
      t,
    ) async {
      _surface(t, const Size(402, 2600));
      final cases = <String, (DayReadings, bool)>{
        'seeded': (readingsOf(_home(), const DayExtras(), seed: _seed()), true),
        'native': (readingsOf(_home(readiness: 71), const DayExtras()), true),
        'exported': (
          readingsOf(
            _home(whoopExport: const {'readiness': 55}),
            const DayExtras(),
          ),
          true,
        ),
        'past date': (calibrating(), false),
        'vitals only': (
          readingsOf(_home(), const DayExtras(), vitalsOnly: true),
          true,
        ),
      };
      for (final MapEntry(key: name, value: (data, today)) in cases.entries) {
        await t.pumpWidget(
          _app(_dashboard(data, today: today, connect: () {})),
        );
        for (final text in cta) {
          expect(find.text(text), findsNothing, reason: '$name: $text');
        }
      }
      // Without a way to connect there is nothing to offer.
      await t.pumpWidget(_app(_dashboard(calibrating())));
      expect(find.text(ParityCopy.skipCalibrationAction), findsNothing);
    });
  });

  group('layout', () {
    for (final size in const [
      Size(320, 568),
      Size(390, 844),
      Size(402, 874),
      Size(430, 932),
    ]) {
      for (final scale in const [1.0, 2.0]) {
        testWidgets('fits ${size.width.round()} pt at ${scale}x text', (
          t,
        ) async {
          _surface(t, size);
          Future<void> walk(Widget page) async {
            await t.pumpWidget(_app(page, scale: scale));
            await t.pump(const Duration(milliseconds: 300));
            for (int i = 0; i < 9; i++) {
              expect(t.takeException(), isNull);
              await t.drag(
                find.byType(Scrollable).hitTestable().first,
                Offset(0, -size.height * .7),
                warnIfMissed: false,
              );
              await t.pump(const Duration(milliseconds: 300));
            }
            expect(t.takeException(), isNull);
            await t.pumpWidget(const SizedBox());
          }

          Widget shell(int index, Widget body) => Scaffold(
            // As in the dark shell: the page runs on under the floating bar.
            extendBody: true,
            body: SafeArea(bottom: false, child: body),
            bottomNavigationBar: RhythmBar(
              index: index,
              select: (_) {},
              coach: () {},
            ),
          );
          final now = todayLabel();
          await walk(
            shell(
              0,
              _dashboard(
                _shownDay,
                insights: () {},
                badge: (_, _, _) => SeedRecoveryBadge(seed: _seed()),
              ),
            ),
          );
          await walk(
            shell(
              0,
              _dashboard(
                readingsOf(_home(), const DayExtras()),
                connect: () {},
              ),
            ),
          );
          await walk(
            shell(
              1,
              HealthLanding(
                data: _shownDay,
                linked: null,
                healthspan: null,
                healthspanFailed: true,
                stress: null,
                open: (_) {},
                onRetry: () {},
                onDetails: () {},
              ),
            ),
          );
          await walk(shell(3, MorePage((_) {})));
          for (final score in _shownDay.scores) {
            await walk(
              Breakdown(
                score: score,
                data: _shownDay,
                date: now,
                onMore: () {},
                badge: score.route == Destination.recovery
                    ? SeedRecoveryBadge(seed: _seed())
                    : null,
                details: switch (score.route) {
                  Destination.recovery => const BehaviorInsightsCard(
                    state: null,
                  ),
                  Destination.strain => const StrainCompositionPanel(
                    cardioStrain: 9.4,
                    muscularPoints: 20,
                  ),
                  _ => null,
                },
              ),
            );
          }
        });
      }
    }
  });

  group('Health landing', () {
    Widget landing({bool vitals = false, List<Comparison?>? comparisons}) =>
        _app(
          Scaffold(
            body: HealthLanding(
              data: _sample(vitalsOnly: vitals, comparisons: comparisons),
              linked: true,
              vitalsOnly: vitals,
              healthspan: null,
              healthspanFailed: true,
              stress: null,
              open: (_) {},
              onDetails: () {},
            ),
          ),
        );

    testWidgets('keeps WHOOP’s order and ticks only assessed columns', (
      t,
    ) async {
      _surface(t, const Size(402, 2400));
      await t.pumpWidget(landing());
      double top(Finder f) => t.getTopLeft(f).dy;
      final order = [
        top(find.text(ParityCopy.statusConnected)),
        top(find.byType(HealthspanHeroCard)),
        top(find.byType(HealthMonitorCard)),
        top(find.byType(StressPreviewCard)),
        top(find.text(ParityCopy.moreHealthDetails)),
      ];
      expect(order, [...order]..sort());
      Finder inCard(Finder f) =>
          find.descendant(of: find.byType(HealthMonitorCard), matching: f);
      expect(inCard(find.byIcon(Icons.check)), findsNWidgets(3));
      expect(inCard(find.byIcon(Icons.arrow_upward)), findsOneWidget);
      expect(inCard(find.byIcon(Icons.remove)), findsOneWidget);
      expect(
        find.text(
          '3/4 assessed within range · Unavailable: ${ParityCopy.colSpo2}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('no range at all never shows a tick', (t) async {
      _surface(t, const Size(402, 2400));
      await t.pumpWidget(landing(comparisons: const []));
      expect(
        find.descendant(
          of: find.byType(HealthMonitorCard),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
      expect(find.text('No personal ranges available yet'), findsOneWidget);
    });

    testWidgets('Vitals only keeps the monitor and drops the stress score', (
      t,
    ) async {
      _surface(t, const Size(402, 2400));
      await t.pumpWidget(landing(vitals: true));
      expect(find.byType(HealthMonitorCard), findsOneWidget);
      expect(find.byType(StressPreviewCard), findsNothing);
      expect(find.text(ParityCopy.goToHealthspan), findsNothing);
    });
  });

  group('live Home', () {
    testWidgets('reads the seed and lifting, and drops them on request', (
      t,
    ) async {
      _surface(t, const Size(402, 874));
      await t.runAsync(() async {
        {
          await WhoopImporter.importFiles([_zip(dir, 16).path]);
          await _putNight(_day, lnHrv: 4.1, rhr: 54, resp: 14.2);
          final start = localDayStartSec(_day)! + 18 * 3600;
          await LocalDb.putSession({
            'id': 'lift',
            'start_ts': start,
            'end_ts': start + 3600,
            'type': 'weight_training',
            'status': 'done',
            'private': 0,
            'source': 'manual',
            'created_at': start,
          });
          await LocalDb.saveStrengthSets(
            'lift',
            strengthSetsToRows([
              for (int i = 0; i < 8; i++)
                LoggedSet('back_squat', 8, loadKg: 80, rpe: 8, at: _at(start)),
            ]),
          );
        }
        final state = AppState.forTesting();
        state.repo = LocalRepositoryImpl(getProfileMap: () => const {});
        Future<void> show(HomeData home) => t.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AppState>.value(value: state),
              ChangeNotifierProvider<UnitsController>(
                create: (_) => UnitsController.seed(UnitSystem.metric),
              ),
            ],
            child: _app(
              Scaffold(
                body: RhythmHome(
                  data: home,
                  day: _day,
                  days: const [_day],
                  goDay: (_) {},
                  notices: const [],
                  loading: false,
                ),
              ),
            ),
          ),
        );
        // Inside runAsync, so the store answers in real time.
        Future<void> settle() async {
          for (int i = 0; i < 30; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            await t.pump(const Duration(milliseconds: 50));
          }
        }

        DayReadings shown() => t.widget<Dashboard>(find.byType(Dashboard)).data;

        await show(_home());
        await settle();
        expect(shown().seeded, isTrue);
        expect(shown().weekSeeds.keys, [_day]);
        expect(find.byType(SeedRecoveryBadge), findsOneWidget);
        expect(shown().strainBlended, isTrue);
        expect(shown().scores[2].note, kStrainIncludesMuscularNote);

        final plain = readingsOf(_home(), const DayExtras());
        await SeedStore.setEnabled(false);
        // At once, before any re-read has finished.
        await t.pump();
        expect(shown().seeded, isFalse);
        expect(shown().weekSeeds, isEmpty);
        expect(shown().scores[1].number, plain.scores[1].number);
        await settle();
        expect(shown().weekSeeds, isEmpty);
        expect(find.byType(SeedRecoveryBadge), findsNothing);

        await SeedStore.setEnabled(true);
        await settle();
        expect(shown().seeded, isTrue);
        await show(_home(readiness: 71));
        await t.pump();
        expect(shown().scores[1].number, '71');
        expect(shown().scores[1].note, isEmpty);
        await settle();
        await t.pumpWidget(const SizedBox());
        state.dispose();
      });
    });
  });

  testWidgets('WHOOP sync is tried at launch and on every resume, not after', (
    t,
  ) async {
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

  group('the real dark shell', () {
    Future<void> settle(WidgetTester t) => settleLiveGuide(t, frames: 12);
    Scaffold shellScaffold(WidgetTester t) => t.widget<Scaffold>(
      find.byWidgetPredicate(
        (w) => w is Scaffold && w.bottomNavigationBar != null,
      ),
    );

    /// The last card of a page scrolled to its end sits above the bar.
    void clearsBar(WidgetTester t, Type page) {
      final list = t.widget<ListView>(
        find
            .descendant(of: find.byType(page), matching: find.byType(ListView))
            .first,
      );
      final bar = t.getRect(find.byType(RhythmBar));
      final pill = t.getRect(
        find
            .descendant(
              of: find.byType(RhythmBar),
              matching: find.byType(BackdropFilter),
            )
            .first,
      );
      final screen = t.view.physicalSize / t.view.devicePixelRatio;
      expect(bar.bottom, screen.height);
      expect(
        screen.height - list.padding!.resolve(TextDirection.ltr).bottom,
        lessThan(pill.top),
        reason: '$page',
      );
    }

    testWidgets('the dark bar floats as frosted glass over the page', (
      t,
    ) async {
      tolerateKnownNextOverflows();
      final app = await pumpLiveGuideApp(
        t,
        brightness: Brightness.dark,
        size: const Size(402, 874),
      );
      expect(shellScaffold(t).extendBody, isTrue);
      expect(shellScaffold(t).bottomNavigationBar, isA<RhythmBar>());
      // The pill and the Coach orb each blur what scrolls beneath them.
      expect(
        find.descendant(
          of: find.byType(RhythmBar),
          matching: find.byType(BackdropFilter),
        ),
        findsNWidgets(2),
      );
      expect(
        find.descendant(
          of: find.byType(RhythmBar),
          matching: find.byType(ColoredBox),
        ),
        findsNothing,
      );
      // The page runs to the bottom edge, under the bar.
      expect(
        t.getRect(find.byType(Dashboard)).bottom,
        t.getRect(find.byType(RhythmBar)).bottom,
      );
      clearsBar(t, Dashboard);
      await t.tap(find.text(ParityCopy.navHealth));
      await settle(t);
      clearsBar(t, HealthLanding);
      await t.tap(find.text(ParityCopy.navMore));
      await settle(t);
      clearsBar(t, MorePage);
      expect(t.takeException(), isNull);
      app.dispose();
    });
    testWidgets('Home, Health, More and back', (t) async {
      tolerateKnownNextOverflows();
      final app = await pumpLiveGuideApp(t, brightness: Brightness.dark);
      expect(find.byType(RhythmHome), findsOneWidget);

      // A breakdown mounts the wired sections.
      for (final (ring, section) in [
        (ParityCopy.ringSleep, SleepCoachView),
        (ParityCopy.ringRecovery, BehaviorInsightsCard),
      ]) {
        await t.tap(find.text(ring).first);
        await settle(t);
        final target = find.byType(section);
        await t.scrollUntilVisible(
          target,
          200,
          scrollable: find
              .descendant(
                of: find.byType(Breakdown),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(target, findsOneWidget);
        app.navigator.pop();
        await settle(t);
      }

      await t.tap(find.text(ParityCopy.navHealth));
      await settle(t);
      expect(find.byType(HealthHome), findsOneWidget);
      expect(find.byType(HealthScreen), findsNothing);
      expect(find.text(ParityCopy.statusNotPaired), findsOneWidget);

      await t.tap(find.text(ParityCopy.statusNotPaired));
      await settle(t);
      expect(find.byType(BandCheck), findsOneWidget);
      app.navigator.pop();
      await settle(t);

      // The full upstream page stays one tap away.
      final details = find.text(ParityCopy.moreFitnessAge);
      await t.scrollUntilVisible(
        details,
        250,
        scrollable: find
            .descendant(
              of: find.byType(HealthLanding),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // The page runs on under the floating bar: bring the row clear of it.
      await Scrollable.ensureVisible(t.element(details), alignment: .5);
      await settle(t);
      await t.tap(details);
      await settle(t);
      expect(find.byType(HealthScreen), findsOneWidget);
      app.navigator.pop();
      await settle(t);

      await t.tap(find.text(ParityCopy.navMore));
      await settle(t);
      await t.tap(find.text(ParityCopy.moreHealthspan));
      await settle(t);
      expect(find.byType(HealthspanPage), findsOneWidget);
      app.navigator.pop();
      await settle(t);
      final whoop = find.text(ParityCopy.moreWhoopAccount);
      await t.scrollUntilVisible(
        whoop,
        200,
        scrollable: find
            .descendant(
              of: find.byType(MorePage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(t.element(whoop), alignment: .5);
      await settle(t);
      await t.tap(whoop);
      await settle(t);
      expect(find.byType(WhoopConnectScreen), findsOneWidget);
      app.navigator.pop();
      await settle(t);

      // Android Back: More, then Health, then Home.
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.byType(HealthHome).hitTestable(), findsOneWidget);
      await t.binding.handlePopRoute();
      await settle(t);
      expect(find.byType(RhythmHome).hitTestable(), findsOneWidget);
      app.dispose();
    });

    testWidgets('the light theme keeps the full Health screen', (t) async {
      tolerateKnownNextOverflows();
      final app = await pumpLiveGuideApp(t);
      // Light keeps its solid bar and the page stops above it.
      expect(shellScaffold(t).extendBody, isFalse);
      expect(find.byType(RhythmBar), findsNothing);
      await t.tap(find.text('Health').last);
      await settle(t);
      expect(find.byType(HealthScreen), findsOneWidget);
      expect(find.byType(HealthHome), findsNothing);
      app.dispose();
    });

    testWidgets('Vitals only reaches the Health tab live', (t) async {
      tolerateKnownNextOverflows();
      final app = await pumpLiveGuideApp(t, brightness: Brightness.dark);
      await t.tap(find.text(ParityCopy.navHealth));
      await settle(t);
      expect(
        find.byType(StressPreviewCard, skipOffstage: false),
        findsOneWidget,
      );
      VitalsOnlyMode.instance.set(true);
      await settle(t);
      expect(find.byType(StressPreviewCard, skipOffstage: false), findsNothing);
      expect(
        find.byType(HealthMonitorCard, skipOffstage: false),
        findsOneWidget,
      );
      VitalsOnlyMode.instance.set(false);
      await settle(t);
      app.dispose();
    });
  });

  // Last: the connect screen loads the shared WHOOP client, whose stored
  // futures belong to this test's zone. Earlier tests need it untouched.
  group('live Home WHOOP CTA', () {
    testWidgets('a calibrating day opens WHOOP connect from Home', (t) async {
      _surface(t, const Size(402, 874));
      // Locked storage: the connect screen reads nothing into the shared
      // WHOOP client, so later tests still see a cold launch.
      final before = FlutterSecureStoragePlatform.instance;
      FlutterSecureStoragePlatform.instance = _LockedStorage();
      addTearDown(() => FlutterSecureStoragePlatform.instance = before);
      final state = await t.runAsync(() async {
        final state = AppState.forTesting();
        state.repo = LocalRepositoryImpl(getProfileMap: () => const {});
        Widget home(String today, {HomeData? data}) => MultiProvider(
          providers: [
            ChangeNotifierProvider<AppState>.value(value: state),
            ChangeNotifierProvider<UnitsController>(
              create: (_) => UnitsController.seed(UnitSystem.metric),
            ),
            ChangeNotifierProvider<ThemeController>(
              create: (_) =>
                  ThemeController.seed(AppThemeChoice.dark, Brightness.dark),
            ),
          ],
          child: _app(
            Scaffold(
              body: RhythmHome(
                data: data ?? _home(day: today),
                day: today,
                days: [today],
                goDay: (_) {},
                notices: const [],
                loading: false,
              ),
            ),
          ),
        );
        Future<void> settle() async {
          for (int i = 0; i < 20; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            await t.pump(const Duration(milliseconds: 50));
          }
        }

        // Today, with no WHOOP history: nothing can stand in yet.
        final today = todayLabel();
        // A night still in progress hides the score, and an established
        // baseline has no wait to skip: neither is offered the shortcut.
        for (final other in [
          HomeData(
            dayId: today,
            recoveryState: 'night_in_progress',
            readiness: const Metric(value: 70),
          ),
          HomeData(
            dayId: today,
            readiness: const Metric(note: 'unstable_baseline:z=7,cap=5'),
          ),
        ]) {
          await t.pumpWidget(home(today, data: other));
          await settle();
          expect(t.widget<Dashboard>(find.byType(Dashboard)).connect, isNull);
          expect(find.text(ParityCopy.skipCalibrationTitle), findsNothing);
        }
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(home(today));
        await settle();
        final data = t.widget<Dashboard>(find.byType(Dashboard)).data;
        expect(data.seeded, isFalse);
        expect(data.recovery, isNull);
        final action = find.text(ParityCopy.skipCalibrationAction);
        expect(find.text(ParityCopy.skipCalibrationTitle), findsOneWidget);
        await _reveal(t, action);
        return state;
      });
      // In the test's own zone, so the connect screen's storage read settles
      // before the test ends.
      await t.tap(find.text(ParityCopy.skipCalibrationAction));
      for (int i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(WhoopConnectScreen), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      state!.dispose();
    });
  });
}
