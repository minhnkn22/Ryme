import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/rhythm/band_model.dart';
import 'package:openstrap_edge/rhythm/compare.dart';
import 'package:openstrap_edge/rhythm/day.dart';
import 'package:openstrap_edge/rhythm/lab_view.dart';
import 'package:openstrap_edge/rhythm/model_reader.dart';
import 'package:openstrap_edge/rhythm/model_settings.dart';
import 'package:openstrap_edge/rhythm/open_models.dart';
import 'package:openstrap_edge/rhythm/score_fit.dart';
import 'package:openstrap_edge/rhythm/score_lab.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String label(int i) => dayLabelBefore('2026-01-01', -i)!;
String localZone(String day) {
  final offset = DateTime.fromMillisecondsSinceEpoch(
    localDayStartSec(day)! * 1000,
  ).timeZoneOffset.inMinutes;
  final hours = (offset.abs() ~/ 60).toString().padLeft(2, '0');
  final minutes = (offset.abs() % 60).toString().padLeft(2, '0');
  return 'UTC${offset < 0 ? '-' : '+'}$hours:$minutes';
}

BandDay night(
  int i, {
  String source = 'test',
  bool gap = false,
  double duration = 408,
}) {
  final key = label(i), midnight = localDayStartSec(key)!;
  final samples = Uint8List((localDayEndSec(key)! - midnight) ~/ 60);
  samples.fillRange(0, samples.length, 65);
  samples.fillRange(600, 660, 160);
  if (gap) samples.fillRange(300, 322, 0);
  return BandDay(
    day: key,
    source: source,
    pulse: samples,
    night: (start: midnight - 3600, end: midnight + 23000),
    hrv: 55 + 8 * math.sin(i),
    weighted: 56 + 5 * math.sin(i),
    asleep: duration,
    need: 480,
    efficiency: 91,
    nap: 0,
    rest: 60,
    ceiling: 190,
    strain: 15.8,
    recovery: 60,
    stress: 32,
  );
}

Map<String, Map<String, dynamic>> refs(int n) => {
  for (int i = 0; i < n; i++)
    label(i): {
      'rmssd': 55 + math.sin(i) * 8,
      'consistencyPct': 84,
      'effPct': 91,
      'asleepMin': 408,
      'needMin': 480,
      'performancePct': 77,
      'recovery': 70,
      'strain': 16.0,
      'cycle start time': localDayStartSec(label(i))! - 3600,
      'cycle end time': localDayStartSec(label(i + 1))! - 3600,
    },
};
BandHistory history(int n) =>
    BandHistory({for (int i = 0; i < n; i++) label(i): night(i)});
List<Example> examples(int count, {bool reverse = false}) => [
  for (int i = 0; i < count; i++)
    (
      pair: (
        day: label(i),
        prediction: 50.0 + i % 13,
        reference: (reverse && i >= count - 30 ? 45.0 : 55.0) + i % 13,
        base: 48.0 + i % 13,
      ),
      feature: null,
    ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  test(
    'published formula constants agree with independent double precision fixtures',
    () {
      expect(openSleep(408, 480, 84, 91), closeTo(84.84614021804775, 1e-9));
      expect(
        openRecovery(
          55,
          80,
          60,
          List.generate(30, (i) => 50 * math.exp(math.sin(i) * .22)),
        ),
        closeTo(80.86703619926871, 1e-9),
      );
      final s = openStrain(
        (start: 0, end: 45 * 60),
        List.generate(45, (i) => (at: 60 * i, value: 150.0)),
        60,
        190,
      )!;
      expect(s.score, closeTo(11.627989081720173, 1e-9));
      expect(s.minutes, [0, 0, 45, 0, 0, 0]);
    },
  );
  test('do not invent sleep targets, HRV history or typical consistency', () {
    expect(openSleep(408, 0, 84, 91), isNull);
    expect(openSleep(408, 480, null, 91), isNull);
    expect(openSleep(408, 480, 0, 91), isNull);
    expect(openSleep(double.nan, 480, 84, 91), isNull);
    expect(openRecovery(55, 80, 80, List.filled(29, 55)), isNull);
    expect(openRecovery(55, 80, 80, List.filled(30, 55)..[1] = 0), isNull);
    expect(openRecovery(55, null, 80, List.filled(30, 55)), isNull);
  });
  test('prior debt, saturating strain bonus and actual nap credit', () {
    NeedEstimate? calc(num? nap) => openNeed(
      baseline: 450,
      priorNeed: 500,
      priorAsleep: 410,
      priorPerformance: 70,
      strain: 17,
      nap: nap,
    );
    expect(calc(null), isNull);
    expect(calc(10), (
      minutes: 536.0,
      debt: 45.0,
      strainBonus: 51.0,
      nap: 10.0,
    ));
    expect(calc(0)!.minutes, 546);
  });
  test(
    'weighted HRV uses prior clean windows and rejects sparse traces or overlapping stages',
    () {
      const span = (start: 0, end: 7200);
      const stages = [
        (start: 0, end: 3600, name: 'light'),
        (start: 3600, end: 7200, name: 'deep'),
      ];
      final data = [
        for (int i = 5; i <= 120; i++)
          (at: i * 60, value: i < 63 ? 40.0 : 80.0),
      ];
      expect(weightedNight(span, stages, data), greaterThan(60));
      expect(weightedNight(span, stages, data.take(40).toList()), isNull);
      expect(weightedNight(span, [...stages, stages.last], data), isNull);
    },
  );
  test('four local main sleep windows, no time-zone day arithmetic', () {
    final windows = List.generate(4, (i) => night(i).night);
    expect(scheduleOverlap(windows), 100);
    expect(scheduleOverlap(windows..[0] = null), isNull);
  });
  test(
    'cycle boundaries clip windows, long dropouts and mixed-source histories abstain',
    () {
      final b = history(35);
      final day = label(31);
      final original = b.forDay(day)!;
      expect(original.cycle!.score, closeTo(16.008991321250146, 1e-9));
      expect(original.cycle!.coverage, 1);
      expect(original.recovery, isNotNull);
      expect(original.weightedRecovery, isNotNull);
      expect(original.alternateNeed, isNotNull);
      expect(original.consistency, 100);
      b.days[label(31)] = night(31, gap: true);
      expect(b.forDay(day)!.cycle, isNull);
      b.days[label(31)] = night(31);
      b.days[label(26)] = night(26, source: 'other');
      expect(b.forDay(day)!.recovery, isNull);
      expect(b.forDay(day)!.cycle, isNull);
      expect(b.forDay(label(34))!.cycle, isNull);
      expect(b.forDay(label(2))!.sleep, isNull);
    },
  );
  test('discard duplicate HR bins and invalid ceilings', () {
    const span = (start: 0, end: 120);
    const data = [(at: 0, value: 120.0), (at: 60, value: 125.0)];
    expect(openStrain(span, data, 60, 60), isNull);
    expect(openStrain(span, [data.first, ...data], 60, 190), isNull);
    expect(openStrain(span, [data.first], 60, 190), isNull);
  });
  test(
    'calendar alignment and distinct HRV histories cannot borrow from the export',
    () {
      final b = history(51);
      final r = refs(50);
      LabReport run() => LabReport.evaluate(r, b, [], label(50));
      final first = run();
      expect(first.rows[Check.localRecovery], hasLength(20));
      expect(first.rows[Check.localStrain], hasLength(22));
      expect(first.rows[Check.officialSleep], hasLength(20));
      expect(first.rows[Check.aligned], hasLength(22));
      expect(first.rows[Check.localSleep], hasLength(47));
      final prediction = first.rows[Check.localRecovery]!.last.prediction;
      r[label(49)]!
        ..['rmssd'] = 200
        ..['performancePct'] = 99
        ..['recovery'] = 99;
      final changed = run();
      expect(
        changed.rows[Check.modeledSleep]!.last.prediction,
        isNot(first.rows[Check.modeledSleep]!.last.prediction),
      );
      expect(changed.rows[Check.localRecovery]!.last.prediction, prediction);
      r[label(49)]!['ambiguous'] = true;
      expect(run().rows[Check.localRecovery], hasLength(19));
      expect(run().skipped, 1);
    },
  );
  test('comparison preserves above-target sleep on the standard dial', () {
    final local = history(9);
    local.days[label(7)] = night(7, duration: 528);
    final lab = LabReport.evaluate(refs(8), local, [], label(8));
    final pair = lab.rows[Check.localSleep]!.last;
    expect(pair.base, 110);
    expect(pair.prediction, lessThanOrEqualTo(100));
  });
  test('workout scoring uses only its span and rejects repeated labels', () {
    final b = history(40);
    final start = localDayStartSec(label(35))! + 600 * 60;
    final item = (start: start, end: start + 3600, strain: 15.0);
    final report = LabReport.evaluate(refs(40), b, [item], label(40));
    expect(report.rows[Check.activity]!.single.reference, 15);
    expect(
      LabReport.evaluate(refs(40), b, [
        item,
        item,
      ], label(40)).rows[Check.activity],
      isNull,
    );
  });
  test(
    'agreement quantifies bias, tail error, color changes and exact matches',
    () {
      final stats = Agreement.of([
        (day: label(1), reference: 20.0, prediction: 80.0, base: null),
        (day: label(2), reference: 70.0, prediction: 70.0, base: null),
      ])!;
      expect(stats.colors, 1);
      expect(stats.matches, 1);
      expect(stats.reversals, 1);
      expect(stats.p90, 60);
      expect(stats.mae, 30);
      expect(stats.bias, 30);
    },
  );
  test(
    'training is strictly chronological, 30 unseen pairs, rejects unstable improvements',
    () {
      final data = examples(90);
      final fit = ValidatedFit.learn(
        data.reversed.toList(),
        metric: 'recovery',
      )!;
      expect(fit.after.count, 30);
      expect(fit.trained, 45);
      expect(fit.selected, 15);
      expect(fit.before.mae, 5);
      expect(fit.after.mae, 0);
      expect(fit.fit.through, label(89));
      expect(ValidatedFit.learn(data.sublist(1), metric: 'sleep'), isNull);
      expect(
        ValidatedFit.learn([...data, data.first], metric: 'sleep'),
        isNull,
      );
      expect(
        ValidatedFit.learn(examples(90, reverse: true), metric: 'recovery'),
        isNull,
      );
    },
  );
  test(
    'fit persistence is versioned and corrections only apply on subsequent dates',
    () {
      final fit = ValidatedFit.learn(examples(90), metric: 'recovery')!.fit;
      final settings = ModelSettings(enabled: true, fits: {'recovery': fit});
      final parsed = ModelSettings.load(settings.encode());
      expect(parsed.fits['recovery']!.through, label(89));
      final first = parsed.project(
        Projection(label(89), recovery: 65),
        today: false,
      );
      expect(first.values, {'recovery': 65});
      final later = parsed.project(
        Projection(
          label(90),
          recovery: 65,
          cycle: (coverage: 1, score: 9, minutes: []),
        ),
        today: true,
      );
      expect(later.values, {'recovery': 70});
      expect(later.corrected, {'recovery'});
      expect(ModelSettings.load('broken').enabled, isFalse);
      expect(
        ModelSettings.load(
          settings.encode().replaceFirst('"revision":1', '"revision":0'),
        ).enabled,
        isFalse,
      );
    },
  );
  test('open dials never overwrite stored or imported measurements', () {
    const open = {'sleep': 81.0, 'recovery': 67.2, 'strain': 12.1};
    const d = DayReadings(
      openScores: open,
      recovery: 61,
      minutes: 430,
      need: 500,
      strain: 11.5,
    );
    expect(d.scores.map((s) => s.number), ['81', '67', '12.1']);
    expect(d.scores[1].color, green);
    expect(d.recovery, 61);
    const imported = DayReadings(
      openScores: open,
      performance: 90,
      recovery: 63,
      exportedRecovery: true,
    );
    expect(imported.scores.map((s) => s.number), ['90', '63', '—']);
    expect(
      const DayReadings(
        recovery: 60,
        provisional: true,
        openScores: open,
      ).scores[1].number,
      '60',
    );
  });
  test(
    'real Gen 5 synthetic golden payloads decode without changing stored scores',
    () {
      final file = File('test/fixtures/whoop_freeze/gen5_utc.json');
      final snap = jsonDecode(file.readAsStringSync());
      final row = snap['day_result'][1];
      final d = BandDay.decode({
        ...Map<String, dynamic>.from(row),
        'sensorKey': 'gen5/',
        'window_json': jsonEncode(row['window_json']),
        'payload_json': jsonEncode(row['payload_json']),
      })!;
      expect(d.asleep, 430);
      expect(d.rest, isNotNull);
      expect(d.ceiling, 187.7);
      expect(d.hrv, isNotNull);
      expect(d.pulse.any((h) => h > 0), isTrue);
      final wake = DateTime.fromMillisecondsSinceEpoch(
        (row['window_json']['offset_ms'] as num).round(),
      );
      expect(d.night != null, dayLabelOf(wake) == d.day);
    },
  );
  test(
    'on-device comparison reads compressed SQLite history and ZIP-compatible exports without imports',
    () async {
      final tmp = await Directory.systemTemp.createTemp('rhythm-scoring-');
      LocalDb.dbName = '${tmp.path}/scores.db';
      SharedPreferences.setMockInitialValues({});
      addTearDown(() async {
        await LocalDb.close();
        await tmp.delete(recursive: true);
      });
      final lines = [
        'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,Day Strain,Heart rate variability (ms),Sleep onset,Wake onset,Sleep performance %,Sleep consistency %,Asleep duration (min),Sleep need (min),Sleep efficiency %',
      ];
      for (int i = 0; i < 35; i++) {
        final d = night(i);
        final start = localDayStartSec(d.day)!;
        final win = {
          'onset_ms': d.night!.start * 1000,
          'offset_ms': d.night!.end * 1000,
        };
        final series = <String, double?>{
          'rmssd': d.hrv,
          'strain': d.strain,
          'readiness': d.recovery,
          'efficiency': 91,
          'rhr': 60,
          'tst_min': 408,
          'max_hr_used': 190,
          'sleep_need_min': 480,
        };
        await LocalDb.putDayResult(
          dayId: d.day,
          algoVersion: 1,
          source: 'band',
          coverageDevices: '',
          deviceFamily: 'gen5',
          payloadJson: jsonEncode({
            'date': d.day,
            'scalars': series,
            'series': {
              'hr_curve': [
                for (int j = 0; j < d.pulse.length; j++)
                  {'t': start + 60 * j, 'v': d.pulse[j]},
              ],
            },
          }),
          windowJson: jsonEncode(win),
          series: series,
        );
        lines.add(
          '${label(i - 1)} 23:00:00,${d.day} 23:00:00,${localZone(d.day)},75,12.1,54,${label(i - 1)} 23:00:00,${d.day} 06:23:20,80,84,408,480,91',
        );
      }
      final f = File('${tmp.path}/physiological_cycles.csv')
        ..writeAsStringSync(lines.join('\n'));
      final w = File('${tmp.path}/workouts.csv')
        ..writeAsStringSync(
          'Cycle timezone,Workout start time,Workout end time,Activity name,Activity Strain\n${localZone(label(31))},${label(31)} 10:00:00,${label(31)} 11:00:00,Running,12.0',
        );
      final prior = await LocalDb.dayResult(label(33));
      final activities = <ActivityLabel>[];
      await WhoopImporter.readReferenceDays([
        f.path,
        w.path,
      ], activities: activities);
      expect(activities.single.strain, 12);
      final result = await ScoreReport.read([f.path, w.path], today: label(35));
      expect(result.lab!.overlap, 35);
      expect(result.lab!.rows[Check.localRecovery], hasLength(5));
      expect(result.lab!.rows[Check.localStrain], hasLength(6));
      expect(result.lab!.rows[Check.activity], hasLength(1));
      expect(await LocalDb.dayResult(label(33)), prior);
      expect((await LocalDb.sessionsInRange(0, 2000000000)), isEmpty);
      expect(
        (await readBandHistory(label(34), label(34))).forDay(label(34))!.cycle,
        isNull,
      );
    },
  );
  test(
    'shareable summary limits itself to aggregate errors for five or more pairs',
    () {
      final lab = LabReport.evaluate(refs(40), history(41), [], label(40));
      final text = lab.summary!;
      expect(text, contains('Band / Recovery'));
      expect(text, contains('original vs open MAE'));
      expect(text, contains('Export / Sleep formula'));
      expect(text, isNot(contains('2026-')));
      expect(text, isNot(contains('coefficients')));
      final small = LabReport.evaluate(refs(4), history(5), [], label(4));
      expect(small.summary, isNull);
    },
  );
  testWidgets(
    'open model switch persists without an export and can be disabled',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      await Prefs.reload();
      expect(ModelSettings.load().enabled, isFalse);
      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: const CompareScreen()),
      );
      await tester.pumpAndSettle();
      final control = find.text('Open scoring models');
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(ModelSettings.load().enabled, isTrue);
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(ModelSettings.load().enabled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'score report shows independent and export tests on compact displays',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 844);
      addTearDown(tester.view.reset);
      final report = LabReport.evaluate(refs(40), history(41), [], label(40));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: SingleChildScrollView(child: LabView(report))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recovery'), findsOneWidget);
      await tester.tap(find.text('Recovery'));
      await tester.pumpAndSettle();
      expect(find.textContaining('P90 '), findsWidgets);
      await tester.tap(find.text('Export formulas'));
      await tester.pumpAndSettle();
      expect(find.text('Recovery with official sleep'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
