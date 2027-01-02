import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/local_repository_impl.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/rhythm/sleep_coach.dart';
import 'package:openstrap_edge/rhythm/whoop_ref.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:openstrap_edge/ui2/screens/home_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<RymeWriteGuard> _guard() async => (
  generation: ResetGate.generation,
  identity: await LocalDb.storeIdentity(),
);

File _makeWhoopZip(Directory dir, {String recovery = '66', String strain = '12.3'}) {
  const onset = '2026-03-05 23:00:00';
  const wake = '2026-03-06 07:00:00';
  const cycleEnd = '2026-03-06 23:00:00';
  const zone = 'UTC+01:00';
  const cycle = '$onset,$cycleEnd,$zone';

  final files = {
    'physiological_cycles.csv':
        'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,'
        'Resting heart rate (bpm),Heart rate variability (ms),Skin temp (Celsius),'
        'Blood oxygen %,Day Strain,Energy burned (cal),Max HR (bpm),Average HR (bpm),'
        'Sleep onset,Wake onset\n'
        '$cycle,$recovery,52,78.4,33,97,$strain,2100,170,68,$onset,$wake\n',
    'sleeps.csv':
        'Cycle start time,Cycle end time,Cycle timezone,Sleep onset,Wake onset,'
        'Sleep performance %,Respiratory rate (rpm),Asleep duration (min),'
        'In bed duration (min),Light sleep duration (min),Deep (SWS) duration (min),'
        'REM duration (min),Awake duration (min),Sleep need (min),Sleep debt (min),'
        'Sleep efficiency %,Sleep consistency %,Nap\n'
        '$cycle,$onset,$wake,76,14.2,410,460,230,95,85,50,500,40,89.1,84,false\n',
    'workouts.csv':
        'Cycle start time,Cycle end time,Cycle timezone,Workout start time,'
        'Workout end time,Duration (min),Activity name,Activity Strain,'
        'Energy burned (cal),Max HR (bpm)\n'
        '$cycle,2026-03-06 18:00:00,2026-03-06 18:45:00,45,Weightlifting,10.5,340,160\n',
  };
  final archive = Archive();
  for (final e in files.entries) {
    final bytes = utf8.encode(e.value);
    archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return File(p.join(dir.path, 'whoop_${recovery}_$strain.zip'))
    ..writeAsBytesSync(ZipEncoder().encode(archive));
}

WhoopApiMappedBatch _equivalentApiBatch() => WhoopImporter.mapApiRecords(
  cycles: [
    {
      'id': 501,
      'user_id': 7,
      'start': '2026-03-05T22:00:00.000Z',
      'end': '2026-03-06T22:00:00.000Z',
      'timezone_offset': '+01:00',
      'score_state': 'SCORED',
      'step_count': 8420,
      'score': {
        'strain': 12.3,
        'kilojoule': 2100 * 4.184,
      },
    },
  ],
  recoveries: [
    {
      'cycle_id': 501,
      'sleep_id': 'sl-501',
      'user_id': 7,
      'score_state': 'SCORED',
      'score': {
        'user_calibrating': false,
        'recovery_score': 66,
        'resting_heart_rate': 52,
        'hrv_rmssd_milli': 78.4,
        'spo2_percentage': 97,
        'skin_temp_celsius': 33.0,
      },
    },
  ],
  sleeps: [
    {
      'id': 'sl-501',
      'cycle_id': 501,
      'user_id': 7,
      'start': '2026-03-05T22:00:00.000Z',
      'end': '2026-03-06T06:00:00.000Z',
      'timezone_offset': '+01:00',
      'nap': false,
      'score_state': 'SCORED',
      'score': {
        'stage_summary': {
          'total_in_bed_time_milli': 460 * 60000,
          'total_awake_time_milli': 50 * 60000,
          'total_no_data_time_milli': 15 * 60000,
          'total_light_sleep_time_milli': 230 * 60000,
          'total_slow_wave_sleep_time_milli': 95 * 60000,
          'total_rem_sleep_time_milli': 85 * 60000,
        },
        'sleep_needed': {
          'baseline_milli': 470 * 60000,
          'need_from_sleep_debt_milli': 40 * 60000,
          'need_from_recent_strain_milli': 20 * 60000,
          'need_from_recent_nap_milli': -30 * 60000,
        },
        'respiratory_rate': 14.2,
        'sleep_performance_percentage': 76,
        'sleep_consistency_percentage': 84,
        'sleep_efficiency_percentage': 89.1,
      },
    },
  ],
  workouts: [
    {
      'id': 'wk-501',
      'user_id': 7,
      'start': '2026-03-06T17:00:00.000Z',
      'end': '2026-03-06T17:45:00.000Z',
      'timezone_offset': '+01:00',
      'sport_name': 'Weightlifting',
      'score_state': 'SCORED',
      'score': {
        'strain': 10.5,
        'kilojoule': 340 * 4.184,
        'max_heart_rate': 160,
      },
    },
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    ResetGate.resetForTest();
    SharedPreferences.setMockInitialValues({});
    tmpDir = Directory.systemTemp.createTempSync('whoop_api_import_');
    await LocalDb.close();
    LocalDb.dbName = p.join(tmpDir.path, 'whoop_import.db');
    await LocalDb.instance;
  });

  tearDown(() async {
    ResetGate.resetForTest();
    await LocalDb.close();
    try {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('sparse API sleep does not invent time in bed or efficiency', () async {
    await WhoopImporter.importRecords(
      days: {
        '2026-03-06': {'asleepMin': 380},
        '2026-03-07': {'asleepMin': 380, 'inBedMin': 410},
      },
      workouts: const [],
      channel: 'api',
      guard: await _guard(),
      stillConnected: () => true,
    );
    for (final day in ['2026-03-06', '2026-03-07']) {
      final row = await LocalDb.dayResult(day);
      final payload = jsonDecode(row!['payload_json'] as String);
      final accounting = payload['sleep']['accounting']['value'];
      expect(accounting['in_bed_sec'], day.endsWith('06') ? null : 410 * 60);
      expect(payload['scalars']['efficiency'], isNull);
    }
  });

  test('API and ZIP produce identical canonical scalars and signed nap credit feeds SleepCoach',
      () async {
    // 1. Import ZIP into DB #1 and capture scalars.
    final zip = _makeWhoopZip(tmpDir);
    final zipRes = await WhoopImporter.importFiles([zip.path]);
    expect(zipRes.days, 1);
    expect(zipRes.workouts, 1);
    final zipDay = (await LocalDb.dayResult('2026-03-06'))!;
    final zipPayload = jsonDecode(zipDay['payload_json'] as String) as Map;
    final zipScalars = Map<String, dynamic>.from(zipPayload['scalars'] as Map);

    // 2. Import equivalent API batch into clean DB #2.
    await LocalDb.close();
    LocalDb.dbName = p.join(tmpDir.path, 'whoop_api_only.db');
    await LocalDb.instance;

    final batch = _equivalentApiBatch();
    final apiRes = await WhoopImporter.importRecords(
      days: batch.days,
      workouts: batch.workouts,
      channel: 'api',
      guard: await _guard(),
      stillConnected: () => true,
    );
    expect(apiRes.days, 1);
    expect(apiRes.workouts, 1);

    final apiDay = (await LocalDb.dayResult('2026-03-06'))!;
    final apiPayload = jsonDecode(apiDay['payload_json'] as String) as Map;
    expect(apiPayload['source'], 'whoop_export');
    expect(apiPayload['imported'], isTrue);
    expect(apiPayload['import_channel'], 'api');

    final apiScalars = Map<String, dynamic>.from(apiPayload['scalars'] as Map);
    expect(apiScalars.keys.toSet(), zipScalars.keys.toSet());
    for (final k in zipScalars.keys) {
      expect(
        (apiScalars[k] as num).toDouble(),
        closeTo((zipScalars[k] as num).toDouble(), 1e-6),
        reason: 'scalar $k must match ZIP',
      );
    }

    // Steps must land in ryme_whoop_ref only, never day_result or metric_series.
    expect(apiScalars.containsKey('steps'), isFalse);
    expect(await LocalDb.metricSeries('steps'), isEmpty);
    final refRow = (await LocalDb.rymeWhoopRef()).single;
    final ref = jsonDecode(refRow['json'] as String) as Map<String, dynamic>;
    expect(ref['steps'], 8420);
    // Signed nap credit (-30 min) reduced needMin to 500 and feeds SleepCoach.
    expect(ref['needMin'], closeTo(500.0, 1e-6));
    expect(ref['napCreditMin'], closeTo(-30.0, 1e-6));
    expect(
      (ref['sleepNeeded'] as Map)['need_from_recent_nap_min'],
      closeTo(-30.0, 1e-6),
    );

    final repo = LocalRepositoryImpl(getProfileMap: () => const {});
    final home = await HomeData.loadForDay(repo, '2026-03-06');
    final coach = sleepCoachOf(home: home, day: '2026-03-06', reference: ref);
    expect(coach.needMin, closeTo(500.0, 1e-6));
    expect(coach.minimumMin, closeTo(470.0, 1e-6));
    expect(coach.appliedDebtMin, closeTo(40.0, 1e-6));
    expect(coach.strainMin, closeTo(20.0, 1e-6));
    expect(coach.napCreditMin, closeTo(30.0, 1e-6));

    // Workout mapped via activityTypeKey & kJ -> kcal.
    final start = DateTime.utc(2026, 3, 6, 17).millisecondsSinceEpoch ~/ 1000;
    final wk = (await LocalDb.session('whoop_$start'))!;
    expect(wk['type'], 'weight_training');
    expect((wk['calories'] as num).toDouble(), closeTo(340.0, 1e-6));
    expect((wk['strain'] as num).toDouble(), closeTo(10.5, 1e-6));
    expect(wk['max_hr'], 160);
  });

  test('measured day is kept untouched while WHOOP reference still lands in ryme_whoop_ref',
      () async {
    await LocalDb.putDayResult(
      dayId: '2026-03-06',
      algoVersion: kAlgoVersion,
      source: 'band',
      payloadJson: jsonEncode({
        'date': '2026-03-06',
        'source': 'band',
        'scalars': {'readiness': 88.0, 'rhr': 48.0},
      }),
      windowJson: '{}',
      readiness: 88.0,
      rhr: 48.0,
      series: const {'readiness': 88.0, 'rhr': 48.0},
    );

    final batch = _equivalentApiBatch();
    final res = await WhoopImporter.importRecords(
      days: batch.days,
      workouts: const [],
      channel: 'api',
      guard: await _guard(),
      stillConnected: () => true,
    );
    expect(res.days, 0);
    expect(res.skippedExistingDays, 1);

    final day = (await LocalDb.dayResult('2026-03-06'))!;
    expect((day['readiness'] as num).toDouble(), 88.0);
    expect(LocalDb.isMeasuredDayRow(day), isTrue);

    final refs = await LocalDb.rymeWhoopRef();
    expect(refs, hasLength(1));
    expect(refs.single['date'], '2026-03-06');
    final ref = jsonDecode(refs.single['json'] as String) as Map;
    expect(ref['recovery'], 66);
    expect(ref['steps'], 8420);
  });

  test('ZIP and API deduplicate workouts, preserve edits and deletions, and converge sparse references',
      () async {
    final zip = _makeWhoopZip(tmpDir);
    expect((await WhoopImporter.importFiles([zip.path])).workouts, 1);

    final start = DateTime.utc(2026, 3, 6, 17).millisecondsSinceEpoch ~/ 1000;
    final id = 'whoop_$start';
    await LocalDb.setSessionRpe(id, 8);
    await LocalDb.setSessionPrivate(id, true);

    // Re-sync via API: workout must not be duplicated or overwritten.
    final batch = _equivalentApiBatch();
    final api1 = await WhoopImporter.importRecords(
      days: batch.days,
      workouts: batch.workouts,
      channel: 'api',
      guard: await _guard(),
      stillConnected: () => true,
    );
    expect(api1.workouts, 0);
    final wk = (await LocalDb.session(id))!;
    expect((wk['rpe'] as num).toDouble(), 8.0);
    expect(wk['private'], 1);

    // API reference added steps & sleepNeeded; subsequent sparse ZIP must keep them!
    final sparseZip = File(p.join(tmpDir.path, 'sparse_cycles.csv'))
      ..writeAsStringSync(
        'Cycle start time,Cycle end time,Cycle timezone,Recovery score %,Day Strain\n'
        '2026-03-05 23:00:00,2026-03-06 23:00:00,UTC+01:00,72,13.1\n',
      );
    await WhoopImporter.importFiles([sparseZip.path]);
    final ref = jsonDecode((await LocalDb.rymeWhoopRef()).single['json'] as String) as Map;
    expect(ref['recovery'], 72);
    expect(ref['steps'], 8420, reason: 'sparse ZIP must not erase API steps');
    expect(ref['baselineNeedMin'], closeTo(470.0, 1e-6));

    // Delete workout via repository and verify API sync keeps it deleted.
    await LocalRepositoryImpl(getProfileMap: () => const {}).deleteWorkout(id);
    expect(await LocalDb.session(id), isNull);
    final api2 = await WhoopImporter.importRecords(
      days: batch.days,
      workouts: batch.workouts,
      channel: 'api',
      guard: await _guard(),
      stillConnected: () => true,
    );
    expect(api2.workouts, 0);
    expect(await LocalDb.session(id), isNull);
  });

  test('edge cases: scored sleep with pending parent, missing stages, calibrating recovery, invalid offset, steps-only cycle',
      () async {
    final mapped = WhoopImporter.mapApiRecords(
      cycles: [
        // Pending parent cycle for a scored sleep.
        {
          'id': 1,
          'user_id': 7,
          'start': '2026-03-01T22:00:00.000Z',
          'end': null,
          'timezone_offset': '+01:00',
          'score_state': 'PENDING_SCORE',
          'score': {'strain': 19.9, 'kilojoule': 9999},
        },
        // Cycle with invalid timezone_offset: must be skipped, never phone zone.
        {
          'id': 2,
          'user_id': 7,
          'start': '2026-03-02T22:00:00.000Z',
          'end': '2026-03-03T22:00:00.000Z',
          'timezone_offset': 'Europe/Paris',
          'score_state': 'SCORED',
          'score': {'strain': 10.0, 'kilojoule': 4184},
        },
        // Reference-only cycle (only step_count, pending score).
        {
          'id': 3,
          'user_id': 7,
          'start': '2026-03-04T06:00:00.000Z',
          'end': '2026-03-04T22:00:00.000Z',
          'timezone_offset': '+00:00',
          'score_state': 'PENDING_SCORE',
          'step_count': 6500,
        },
      ],
      sleeps: [
        {
          'id': 's1',
          'cycle_id': 1,
          'user_id': 7,
          'start': '2026-03-01T22:00:00.000Z',
          'end': '2026-03-02T06:00:00.000Z',
          'timezone_offset': '+01:00',
          'nap': false,
          'score_state': 'SCORED',
          'score': {
            'stage_summary': {
              'total_in_bed_time_milli': 480 * 60000,
              'total_awake_time_milli': 30 * 60000,
              'total_light_sleep_time_milli': 250 * 60000,
              // slow_wave intentionally missing -> asleepMin must stay null!
              'total_rem_sleep_time_milli': 100 * 60000,
            },
            'respiratory_rate': 15.0,
          },
        },
      ],
      recoveries: [
        {
          'cycle_id': 1,
          'sleep_id': 's1',
          'user_id': 7,
          'score_state': 'SCORED',
          'score': {
            'user_calibrating': true,
            'recovery_score': 55,
            'resting_heart_rate': 50,
            'hrv_rmssd_milli': 82.0,
          },
        },
      ],
      workouts: const [],
    );

    expect(mapped.days.keys, unorderedEquals(['2026-03-02', '2026-03-04']));
    final d2 = mapped.days['2026-03-02']!;
    expect(d2['strain'], isNull, reason: 'pending parent cycle score skipped');
    expect(d2['recovery'], isNull, reason: 'calibrating recovery score suppressed');
    expect(d2['rhr'], 50);
    expect(d2['rmssd'], 82.0);
    expect(d2['resp'], 15.0);
    expect(d2['deepMin'], isNull);
    expect(d2['asleepMin'], isNull, reason: 'missing stage must not fabricate asleepMin');

    final res = await WhoopImporter.importRecords(
      days: mapped.days,
      workouts: mapped.workouts,
      channel: 'api',
      guard: await _guard(),
      stillConnected: () => true,
    );
    expect(res.days, 1, reason: 'steps-only day writes reference only, not day_result');
    expect(await LocalDb.dayResult('2026-03-02'), isNotNull);
    expect(await LocalDb.dayResult('2026-03-04'), isNull);
    final refDates = {for (final r in await LocalDb.rymeWhoopRef()) r['date']: r};
    expect(refDates.keys, containsAll(['2026-03-02', '2026-03-04']));
    expect((jsonDecode(refDates['2026-03-04']!['json'] as String) as Map)['steps'], 6500);
  });

  test('backfillWhoopRefFromImports fills gaps off-isolate, respects fresher refs, and re-runs after identity change',
      () async {
    // Seed a legacy whoop_export day_result with NO ryme_whoop_ref row.
    await LocalDb.putDayResult(
      dayId: '2026-02-10',
      algoVersion: kAlgoVersion,
      source: 'whoop_export',
      payloadJson: jsonEncode({
        'date': '2026-02-10',
        'imported': true,
        'source': 'whoop_export',
        'scalars': {
          'readiness': 71.0,
          'rhr': 53.0,
          'rmssd': 64.5,
          'resp_rate': 14.5,
          'tst_min': 420.0,
        },
        'sleep': {
          'window': {
            'value': {'onset_ms': 1770678000000, 'offset_ms': 1770706800000},
          },
          'accounting': {
            'value': {'in_bed_sec': 28800, 'wake_sec': 3600},
          },
        },
      }),
      windowJson: '{}',
      series: const {'readiness': 71.0, 'rhr': 53.0, 'rmssd': 64.5},
    );
    // Seed a band day (must be ignored by backfill).
    await LocalDb.putDayResult(
      dayId: '2026-02-11',
      algoVersion: kAlgoVersion,
      source: 'band',
      payloadJson: jsonEncode({
        'date': '2026-02-11',
        'source': 'band',
        'scalars': {'readiness': 80.0, 'rhr': 49.0},
      }),
      windowJson: '{}',
      series: const {'readiness': 80.0, 'rhr': 49.0},
    );
    // Seed a day that ALREADY has a fresher API reference with steps.
    await LocalDb.putDayResult(
      dayId: '2026-02-12',
      algoVersion: kAlgoVersion,
      source: 'whoop_export',
      payloadJson: jsonEncode({
        'date': '2026-02-12',
        'imported': true,
        'source': 'whoop_export',
        'scalars': {'readiness': 60.0},
      }),
      windowJson: '{}',
      series: const {'readiness': 60.0},
    );
    await LocalDb.putRymeWhoopRef(
      [
        {
          'date': '2026-02-12',
          'json': jsonEncode({'recovery': 65, 'steps': 9999}),
          'channel': 'api',
          'updated_at': 1770900000000,
        },
      ],
      guard: await _guard(),
    );

    final firstCount = await backfillWhoopRefFromImports();
    expect(firstCount, 1);

    final refs = {
      for (final r in await LocalDb.rymeWhoopRef())
        r['date'] as String: jsonDecode(r['json'] as String) as Map<String, dynamic>,
    };
    expect(refs.keys, unorderedEquals(['2026-02-10', '2026-02-12']));
    expect(refs['2026-02-10']!['recovery'], 71.0);
    expect(refs['2026-02-10']!['rmssd'], 64.5);
    expect(refs['2026-02-10']!['inBedMin'], 480.0);
    // Fresher API reference was NOT overwritten.
    expect(refs['2026-02-12']!['recovery'], 65);
    expect(refs['2026-02-12']!['steps'], 9999);

    // Second run is a zero-cost no-op thanks to storeIdentity completion marker.
    expect(await backfillWhoopRefFromImports(), 0);

    // Simulate a restore changing store_identity and adding another legacy row.
    final db = await LocalDb.instance;
    await db.execute(
      "INSERT OR REPLACE INTO store_identity(singleton, id) "
      "VALUES(1, 'restored-identity-2')",
    );
    await LocalDb.putDayResult(
      dayId: '2026-02-13',
      algoVersion: kAlgoVersion,
      source: 'whoop_export',
      payloadJson: jsonEncode({
        'date': '2026-02-13',
        'imported': true,
        'source': 'whoop_export',
        'scalars': {'readiness': 75.0, 'rhr': 51.0},
      }),
      windowJson: '{}',
      series: const {'readiness': 75.0, 'rhr': 51.0},
    );

    expect(await backfillWhoopRefFromImports(), 1);
    final afterRestore = {
      for (final r in await LocalDb.rymeWhoopRef()) r['date'] as String,
    };
    expect(afterRestore, contains('2026-02-13'));
  });

  test('reset while importRecords is queued on withStorageOperation writes nothing',
      () async {
    final batch = _equivalentApiBatch();
    final capturedGuard = await _guard();

    final hold = Completer<void>();
    final blocker = withStorageOperation(() => hold.future);

    final queued = WhoopImporter.importRecords(
      days: batch.days,
      workouts: batch.workouts,
      channel: 'api',
      guard: capturedGuard,
      stillConnected: () => true,
    );

    // A reset occurs while importRecords is queued behind blocker.
    ResetGate.enter();
    ResetGate.leave();
    hold.complete();
    await blocker;

    await expectLater(queued, throwsA(isA<StateError>()));
    expect(await LocalDb.dayResult('2026-03-06'), isNull);
    expect(await LocalDb.rymeWhoopRef(), isEmpty);
  });

  test('importRecords fails closed when deletion history cannot be read',
      () async {
    final prevStore = SharedPreferencesStorePlatform.instance;
    SharedPreferencesStorePlatform.instance = _ThrowingPrefsStore();
    SharedPreferences.resetStatic();
    addTearDown(() {
      SharedPreferencesStorePlatform.instance = prevStore;
      SharedPreferences.resetStatic();
    });

    final batch = _equivalentApiBatch();
    await expectLater(
      WhoopImporter.importRecords(
        days: batch.days,
        workouts: batch.workouts,
        channel: 'api',
        guard: await _guard(),
        stillConnected: () => true,
      ),
      throwsA(isA<StateError>()),
    );
    final start = DateTime.utc(2026, 3, 6, 17).millisecondsSinceEpoch ~/ 1000;
    expect(await LocalDb.session('whoop_$start'), isNull);
  });
}

class _ThrowingPrefsStore extends SharedPreferencesStorePlatform {
  @override
  Future<bool> clear() => Future.error(StateError('prefs unavailable'));
  @override
  Future<Map<String, Object>> getAll() =>
      Future.error(StateError('prefs unavailable'));
  @override
  Future<bool> remove(String key) =>
      Future.error(StateError('prefs unavailable'));
  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      Future.error(StateError('prefs unavailable'));
}
