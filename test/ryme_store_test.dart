import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/day_label.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/rhythm/native.dart' as rhythm_native;
import 'package:openstrap_edge/rhythm/parity_copy.dart';
import 'package:openstrap_edge/rhythm/strength_duration.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/state/prefs.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/app_state_derive_harness.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.root);
  final String root;
  @override
  Future<String?> getTemporaryPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

Future<RymeWriteGuard> _currentGuard() async => (
  generation: ResetGate.generation,
  identity: await LocalDb.storeIdentity(),
);

Map<String, Object?> _stressRow(String day, {int throughTs = 1700003600}) => {
  'day': day,
  'start_sec': 1700000000,
  'end_sec': 1700086400,
  'slots': jsonEncode({'scores': [12, 18], 'motion': [0, 1]}),
  'through_ts': throughTs,
  'final': 0,
  'algo': kAlgoVersion,
  'cache_version': 1,
  'input_stamp': 'v1:10:2',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String dbName;
  late Directory tmpDir;
  late PathProviderPlatform prevPaths;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    prevPaths = PathProviderPlatform.instance;
  });

  setUp(() async {
    ResetGate.resetForTest();
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await Prefs.reload();
    tmpDir = Directory.systemTemp.createTempSync('ryme_store_test_');
    PathProviderPlatform.instance = _TestPaths(tmpDir.path);
    await LocalDb.close();
    dbName = p.join(tmpDir.path, 'ryme_store_test.db');
    LocalDb.dbName = dbName;
  });

  tearDown(() async {
    ResetGate.resetForTest();
    await LocalDb.close();
    PathProviderPlatform.instance = prevPaths;
    try {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('schema creation, same-v66 repair, and idempotent reopen', () {
    test('creates all three Ryme tables on fresh install at schema v66', () async {
      await LocalDb.instance;
      expect(LocalDb.schemaVersion, 66);
      final tables = await LocalDb.tableNames();
      expect(
        tables,
        containsAll(['ryme_stress_day', 'ryme_whoop_ref', 'ryme_seed']),
      );
    });

    test('repairs a v66 database missing all three Ryme tables on reopen', () async {
      final db = await LocalDb.instance;
      await db.execute('DROP TABLE ryme_stress_day');
      await db.execute('DROP TABLE ryme_whoop_ref');
      await db.execute('DROP TABLE ryme_seed');
      expect(
        await LocalDb.tableNames(),
        isNot(contains('ryme_stress_day')),
      );

      await LocalDb.close();
      await LocalDb.instance;
      final repaired = await LocalDb.tableNames();
      expect(
        repaired,
        containsAll(['ryme_stress_day', 'ryme_whoop_ref', 'ryme_seed']),
      );
    });

    test('reopening twice preserves stored Ryme rows idempotently', () async {
      await LocalDb.instance;
      final guard = await _currentGuard();
      await LocalDb.putRymeStressDay(_stressRow('2026-03-01'), guard: guard);
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': '2026-03-01',
            'json': jsonEncode({'recovery': 78, 'steps': 9100}),
            'channel': 'api',
            'updated_at': 1700000000000,
          },
        ],
        guard: guard,
      );
      await LocalDb.publishRymeSeed(
        '2026-03-02',
        jsonEncode({'score': 74, 'engine': kAlgoVersion}),
        guard: guard,
      );

      await LocalDb.close();
      await LocalDb.instance;
      await LocalDb.close();
      await LocalDb.instance;

      expect((await LocalDb.rymeStressDay('2026-03-01'))?['day'], '2026-03-01');
      expect((await LocalDb.rymeWhoopRef()).length, 1);
      expect(
        (await LocalDb.rymeSeeds('2026-03-01', '2026-03-10')).keys,
        ['2026-03-02'],
      );
    });
  });

  group('range queries, overlapping sessions, and indexed RR plan', () {
    test('rymeInputRevisions honors inclusive start and exclusive end', () async {
      final db = await LocalDb.instance;
      // Bucket = rec_ts ~/ 900.
      const b0 = 1900000;
      const b1 = 1900001;
      const b2 = 1900002;
      for (final (i, ts) in [b0 * 900, b1 * 900 + 120, b2 * 900].indexed) {
        await db.insert('decoded_onehz', {
          'device_id': '',
          'ts_ms': ts * 1000,
          'rec_ts': ts,
          'counter': i + 1,
          'hr': 60,
        });
      }

      final mid = await LocalDb.rymeInputRevisions(b0 * 900, b2 * 900);
      expect(mid.keys, containsAll([b0, b1]));
      expect(mid.keys, isNot(contains(b2)));
      expect(mid[b0], greaterThan(0));
      expect(mid[b1], greaterThan(0));

      expect(await LocalDb.rymeInputRevisions(b1 * 900, b1 * 900), isEmpty);
      expect(await LocalDb.rymeInputRevisions(b2 * 900, b0 * 900), isEmpty);
    });

    test('rymeSessionsOverlapping handles midnight crossings, boundaries, and projections', () async {
      final db = await LocalDb.instance;
      const dayStart = 1773100800; // arbitrary epoch boundary
      const dayEnd = dayStart + 86400;

      Future<void> addSession({
        required String id,
        required int start,
        int? end,
        String type = 'running',
        String status = 'done',
        String source = 'manual',
        int private = 0,
      }) => db.insert('sessions', {
        'id': id,
        'start_ts': start,
        'end_ts': end,
        'type': type,
        'status': status,
        'source': source,
        'private': private,
        'created_at': start,
      });

      // Ends exactly at dayStart -> excluded.
      await addSession(id: 'ends_at_start', start: dayStart - 3600, end: dayStart);
      // Crosses midnight from prior day -> included.
      await addSession(
        id: 'cross_midnight',
        start: dayStart - 1800,
        end: dayStart + 1800,
        type: 'strength_trainer',
        source: 'whoop',
        private: 1,
      );
      // Inside day -> included.
      await addSession(
        id: 'midday',
        start: dayStart + 3600,
        end: dayStart + 7200,
        type: 'cycling',
      );
      // Starts exactly at dayEnd -> excluded.
      await addSession(id: 'starts_at_end', start: dayEnd, end: dayEnd + 3600);
      // Live session -> excluded.
      await addSession(
        id: 'still_live',
        start: dayStart + 10000,
        end: null,
        status: 'live',
      );

      final rows = await LocalDb.rymeSessionsOverlapping(dayStart, dayEnd);
      expect(rows.map((r) => r['id']).toList(), ['cross_midnight', 'midday']);
      final first = rows.first;
      expect(
        first.keys.toSet(),
        {'id', 'type', 'source', 'start_ts', 'end_ts', 'status', 'private'},
      );
      expect(first['type'], 'strength_trainer');
      expect(first['source'], 'whoop');
      expect(first['status'], 'done');
      expect(first['private'], 1);
      expect(await LocalDb.rymeSessionsOverlapping(dayEnd, dayStart), isEmpty);
    });

    test('decodedRrByRecTsRange uses idx_decoded_rr_rects index plan', () async {
      final db = await LocalDb.instance;
      final plan = await db.rawQuery(
        'EXPLAIN QUERY PLAN '
        'SELECT rec_ts, beat_index, rr_ts_ms, rr_ms, beat_ts_ms, device_id '
        'FROM decoded_rr '
        'WHERE rec_ts >= ? AND rec_ts <= ? AND (source IS NULL) '
        'ORDER BY rec_ts ASC, beat_index ASC',
        [1700000000, 1700003600],
      );
      final details = plan.map((r) => '${r['detail']}').join(' | ');
      expect(details, contains('idx_decoded_rr_rects'));
      expect(details, isNot(contains('USE TEMP B-TREE')));
    });
  });

  group('ryme_seed concurrency and compatibility', () {
    test('concurrent seed insert freezes first winner and replaces incompatible seeds', () async {
      await LocalDb.instance;
      final guard = await _currentGuard();
      final first = jsonEncode({
        'day': '2026-04-01',
        'score': 71.0,
        'engine': kAlgoVersion,
        'model_version': 1,
        'family': 'gen4',
      });
      final second = jsonEncode({
        'day': '2026-04-01',
        'score': 83.0,
        'engine': kAlgoVersion,
        'model_version': 1,
        'family': 'gen4',
      });

      final results = await Future.wait([
        LocalDb.publishRymeSeed('2026-04-01', first, guard: guard),
        LocalDb.publishRymeSeed('2026-04-01', second, guard: guard),
      ]);
      expect(results[0], first);
      expect(results[1], first);

      // Incompatible model/family replaces transactionally.
      final upgraded = jsonEncode({
        'day': '2026-04-01',
        'score': 76.0,
        'engine': kAlgoVersion,
        'model_version': 2,
        'family': 'gen5',
      });
      final committed = await LocalDb.publishRymeSeed(
        '2026-04-01',
        upgraded,
        guard: guard,
      );
      expect(committed, upgraded);

      final range = await LocalDb.rymeSeeds('2026-04-01', '2026-04-02');
      expect(range, {'2026-04-01': upgraded});
      expect(await LocalDb.rymeSeeds('2026-04-02', '2026-04-02'), isEmpty);
    });
  });

  group('ryme_whoop_ref sparse merge and range bounds', () {
    test('merges sparse ZIP over API without erasing API-only fields or mixing sleep stages', () async {
      await LocalDb.instance;
      final guard = await _currentGuard();

      // 1. API row with steps + full sleep stages + scores.
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': '2026-04-10',
            'json': jsonEncode({
              'recovery': 80,
              'rhr': 52,
              'steps': 9400,
              'asleepMin': 450,
              'lightMin': 220,
              'deepMin': 110,
              'remMin': 120,
              'sleepOnset': 1775775600,
              'sleepWake': 1775802600,
              'needMin': 480,
              'performancePct': 94,
            }),
            'channel': 'api',
            'updated_at': 1000,
          },
        ],
        guard: guard,
      );

      // 2. Sparse ZIP row (no sleep, null steps) updates recovery & adds strain,
      // keeping API steps and prior sleep intact.
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': '2026-04-10',
            'json': jsonEncode({
              'recovery': 82,
              'strain': 13.4,
              'steps': null,
            }),
            'channel': 'zip',
            'updated_at': 2000,
          },
        ],
        guard: guard,
      );

      var rows = await LocalDb.rymeWhoopRef(from: '2026-04-10', before: '2026-04-11');
      expect(rows.length, 1);
      expect(rows.single['channel'], 'zip');
      expect(rows.single['updated_at'], 2000);
      var merged = jsonDecode(rows.single['json'] as String) as Map<String, dynamic>;
      expect(merged['recovery'], 82);
      expect(merged['rhr'], 52);
      expect(merged['strain'], 13.4);
      expect(merged['steps'], 9400);
      expect(merged['asleepMin'], 450);
      expect(merged['remMin'], 120);
      expect(merged['needMin'], 480);

      // 3. New partial sleep row on the exact same window must not mix prior
      // stages (remMin omitted) while preserving exact-window sleep scores.
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': '2026-04-10',
            'json': jsonEncode({
              'asleepMin': 430,
              'lightMin': 210,
              'deepMin': 100,
              'sleepOnset': 1775775600,
              'sleepWake': 1775802600,
            }),
            'channel': 'api',
            'updated_at': 3000,
          },
        ],
        guard: guard,
      );
      rows = await LocalDb.rymeWhoopRef(from: '2026-04-10', before: '2026-04-11');
      merged = jsonDecode(rows.single['json'] as String) as Map<String, dynamic>;
      expect(merged['asleepMin'], 430);
      expect(merged['lightMin'], 210);
      expect(merged.containsKey('remMin'), isFalse);
      expect(merged['needMin'], 480);
      expect(merged['steps'], 9400);

      // 4. fillOnly fills missing dates without overwriting existing rows.
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': '2026-04-10',
            'json': jsonEncode({'recovery': 10}),
            'channel': 'zip',
            'updated_at': 500,
          },
          {
            'date': '2026-04-11',
            'json': jsonEncode({'recovery': 65}),
            'channel': 'zip',
            'updated_at': 500,
          },
        ],
        guard: guard,
        fillOnly: true,
      );
      final all = await LocalDb.rymeWhoopRef(from: '2026-04-10', before: '2026-04-12');
      expect(all.map((r) => r['date']).toList(), ['2026-04-10', '2026-04-11']);
      final kept = jsonDecode(all.first['json'] as String) as Map<String, dynamic>;
      expect(kept['recovery'], 82);
      expect(
        await LocalDb.rymeWhoopRef(from: '2026-04-10', before: '2026-04-10'),
        isEmpty,
      );
    });
  });

  group('putDayResult WHOOP conditional guard vs ordinary behavior', () {
    test('skips all canonical writes when a measured day arrives before commit', () async {
      await LocalDb.instance;
      const day = '2026-03-10';
      // Measured band row lands before WHOOP commit.
      await LocalDb.putDayResult(
        dayId: day,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({'date': day, 'scalars': {'readiness': 88}}),
        windowJson: '{}',
        finalized: true,
        source: 'band',
        readiness: 88,
        series: const {'readiness': 88},
      );

      final guard = await _currentGuard();
      var conflicts = 0;
      await LocalDb.putDayResult(
        dayId: day,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'date': day,
          'imported': true,
          'source': 'whoop_export',
          'scalars': {'readiness': 42},
        }),
        windowJson: '{}',
        finalized: true,
        source: 'whoop_export',
        readiness: 42,
        series: const {'readiness': 42},
        whoopGuard: guard,
        onMeasuredConflict: () => conflicts++,
      );

      expect(conflicts, 1);
      final stored = await LocalDb.dayResult(day);
      expect((stored?['readiness'] as num?)?.toDouble(), 88);
      final series = await LocalDb.metricSeries('readiness');
      expect((series.single['value'] as num).toDouble(), 88);
    });

    test('keeps past day open when raw 1 Hz arrives between preflight and commit', () async {
      final db = await LocalDb.instance;
      const day = '2026-03-12';
      final mid = localDayStartSec(day)! + 3600;
      await db.insert('decoded_onehz', {
        'device_id': '',
        'ts_ms': mid * 1000,
        'rec_ts': mid,
        'counter': 1,
        'hr': 58,
      });

      final guard = await _currentGuard();
      await LocalDb.putDayResult(
        dayId: day,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({
          'date': day,
          'imported': true,
          'source': 'whoop_export',
        }),
        windowJson: '{}',
        finalized: true,
        source: 'whoop_export',
        readiness: 70,
        whoopGuard: guard,
      );

      final stored = await LocalDb.dayResult(day);
      expect(stored?['finalized'], 0);
    });

    test('keeps today open with no raw, while finalizing raw-free past days', () async {
      await LocalDb.instance;
      final guard = await _currentGuard();
      final today = todayLabel();
      final past = dayLabelBefore(today, 5)!;

      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({'date': today, 'imported': true, 'source': 'whoop_export'}),
        windowJson: '{}',
        finalized: true,
        source: 'whoop_export',
        whoopGuard: guard,
      );
      await LocalDb.putDayResult(
        dayId: past,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({'date': past, 'imported': true, 'source': 'whoop_export'}),
        windowJson: '{}',
        finalized: true,
        source: 'whoop_export',
        whoopGuard: guard,
      );

      expect((await LocalDb.dayResult(today))?['finalized'], 0);
      expect((await LocalDb.dayResult(past))?['finalized'], 1);
    });

    test('ordinary putDayResult without whoopGuard keeps unmodified behavior', () async {
      await LocalDb.instance;
      final today = todayLabel();
      var conflicts = 0;
      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({'date': today, 'scalars': {'readiness': 60}}),
        windowJson: '{}',
        finalized: true,
        readiness: 60,
        series: const {'readiness': 60},
      );
      // Ordinary overwrite replaces directly and keeps finalized: 1 on today.
      await LocalDb.putDayResult(
        dayId: today,
        algoVersion: kAlgoVersion,
        payloadJson: jsonEncode({'date': today, 'scalars': {'readiness': 75}}),
        windowJson: '{}',
        finalized: true,
        readiness: 75,
        series: const {'readiness': 75},
        onMeasuredConflict: () => conflicts++,
      );
      expect(conflicts, 0);
      final stored = await LocalDb.dayResult(today);
      expect(stored?['finalized'], 1);
      expect((stored?['readiness'] as num?)?.toDouble(), 75);
    });
  });

  group('deleteDays, wipeAll, and stale write guards', () {
    test('deleteDays removes day rows, invalidates later seeds, and rotates identity', () async {
      await LocalDb.instance;
      final guard = await _currentGuard();

      for (final d in ['2026-03-01', '2026-03-05', '2026-03-08']) {
        await LocalDb.putRymeStressDay(_stressRow(d), guard: guard);
        await LocalDb.putRymeWhoopRef(
          [
            {
              'date': d,
              'json': jsonEncode({'recovery': 75}),
              'channel': 'api',
              'updated_at': 1000,
            },
          ],
          guard: guard,
        );
        await LocalDb.publishRymeSeed(
          d,
          jsonEncode({'day': d, 'score': 75}),
          guard: guard,
        );
      }

      await LocalDb.deleteDays({'2026-03-05'});

      expect(await LocalDb.rymeStressDay('2026-03-01'), isNotNull);
      expect(await LocalDb.rymeStressDay('2026-03-05'), isNull);
      expect(await LocalDb.rymeStressDay('2026-03-08'), isNotNull);

      final refs = await LocalDb.rymeWhoopRef();
      expect(refs.map((r) => r['date']).toList(), ['2026-03-01', '2026-03-08']);

      // Seed on 2026-03-01 predates deleted history and stays; 03-05 and 03-08 go.
      final seeds = await LocalDb.rymeSeeds('2026-03-01', '2026-03-10');
      expect(seeds.keys.toList(), ['2026-03-01']);

      // Old guard is now stale because deleteDays rotated storeIdentity.
      await expectLater(
        LocalDb.putRymeStressDay(_stressRow('2026-03-09'), guard: guard),
        throwsStateError,
      );
    });

    test('wipeAll clears all three Ryme tables and blocks late stale writers', () async {
      await LocalDb.instance;
      final stale = await _currentGuard();
      await LocalDb.putRymeStressDay(_stressRow('2026-03-01'), guard: stale);
      await LocalDb.putRymeWhoopRef(
        [
          {
            'date': '2026-03-01',
            'json': jsonEncode({'recovery': 70}),
            'channel': 'zip',
            'updated_at': 1000,
          },
        ],
        guard: stale,
      );
      await LocalDb.publishRymeSeed(
        '2026-03-01',
        jsonEncode({'score': 70}),
        guard: stale,
      );

      ResetGate.enter();
      await LocalDb.wipeAll();
      ResetGate.leave();

      expect(await LocalDb.rymeStressDay('2026-03-01'), isNull);
      expect(await LocalDb.rymeWhoopRef(), isEmpty);
      expect(await LocalDb.rymeSeeds('2026-01-01', '2027-01-01'), isEmpty);

      await expectLater(
        LocalDb.putRymeStressDay(_stressRow('2026-03-02'), guard: stale),
        throwsStateError,
      );
      await expectLater(
        LocalDb.putRymeWhoopRef(
          [
            {
              'date': '2026-03-02',
              'json': '{}',
              'channel': 'api',
              'updated_at': 1000,
            },
          ],
          guard: stale,
        ),
        throwsStateError,
      );
      await expectLater(
        LocalDb.publishRymeSeed('2026-03-02', '{}', guard: stale),
        throwsStateError,
      );
      await expectLater(
        LocalDb.putDayResult(
          dayId: '2026-03-02',
          algoVersion: kAlgoVersion,
          payloadJson: '{}',
          windowJson: '{}',
          whoopGuard: stale,
        ),
        throwsStateError,
      );
    });
  });

  group('DeriveCoordinator, AppState seams, Prefs, and shared copy', () {
    test('light and heavy foreground derive passes trigger stress cache safely', () async {
      await LocalDb.instance;
      final app = AppState.forTesting();
      addTearDown(app.dispose);
      app.debugDeriveRun = deriveHook();
      app.debugRescanRecent = (_) async => 0;

      var calls = 0;
      var failFirst = true;
      app.debugCatchUpStressCache = () async {
        calls++;
        if (failFirst) {
          failFirst = false;
          throw StateError('transient cache failure');
        }
      };

      // Light pass: hook throws, must not throw into derive or leave a sticky latch.
      await app.debugAfterDrain(heavy: false);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);

      // Heavy pass: runs again cleanly.
      await app.debugAfterDrain(heavy: true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);

      // Failed derive pass skips stress cache catch-up.
      app.debugDeriveRun = deriveHook(throws: StateError('derive failed'));
      await app.debugAfterDrain(heavy: false);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
    });

    test('runWhoopImport forwards engine/profile and preserves partial-import signaling', () async {
      await LocalDb.instance;
      final app = AppState.forTesting();
      addTearDown(app.dispose);

      DerivationEngine? seenEngine;
      Profile? seenProfile;
      final log = SignalLog(app);

      final ok = await app.runWhoopImport((engine, profile) async {
        seenEngine = engine;
        seenProfile = profile;
        return WhoopImportResult(3, 2, 1);
      });
      expect(seenEngine, isNotNull);
      expect(seenProfile, isA<Profile>());
      expect(ok.days, 3);
      expect(app.lastWhoopImport?.days, 3);
      expect(log.events, ['r', 't']);

      final partial = WhoopImportResult(1, 0);
      await expectLater(
        app.runWhoopImport((engine, profile) async {
          throw WhoopPartialImportException(StateError('partial'), partial);
        }),
        throwsA(isA<WhoopPartialImportException>()),
      );
      expect(app.lastWhoopImport, same(partial));
      expect(log.events, ['r', 't', 'r', 't']);
    });

    test('resetAllData calls WHOOP wipe hook and flags resetLeftIntegrationCreds on failure', () async {
      await LocalDb.instance;
      final guard = await _currentGuard();
      await LocalDb.putRymeStressDay(_stressRow('2026-03-01'), guard: guard);

      final app = AppState.forTesting();
      addTearDown(app.dispose);
      var wipeCalls = 0;
      app.debugResetWhoopForWipe = () async {
        wipeCalls++;
        throw StateError('keychain unavailable');
      };

      await app.resetAllData();
      expect(wipeCalls, 1);
      expect(app.resetLeftIntegrationCreds, isTrue);
      expect(await LocalDb.rymeStressDay('2026-03-01'), isNull);
      expect(ResetGate.active, isFalse);
    });

    test('Prefs rymeSeedEnabled and rymeLeanMassJson defaults and acknowledged writes', () async {
      expect(Prefs.rymeSeedEnabled, isTrue);
      expect(Prefs.rymeLeanMassJson, '');

      expect(await Prefs.setRymeSeedEnabled(false), isTrue);
      expect(Prefs.rymeSeedEnabled, isFalse);

      const entry = '{"kg":64.5,"day":"2026-04-01"}';
      expect(await Prefs.setRymeLeanMassJson(entry), isTrue);
      expect(Prefs.rymeLeanMassJson, entry);
    });

    test('strengthDuration is extracted and re-exported identically from native.dart', () {
      const sessions = [
        {'type': 'Weight training', 'start_ts': 1000, 'end_ts': 2800},
        {'type': 'Weight training', 'start_ts': 2200, 'end_ts': 4000},
        {'type': 'Running', 'start_ts': 4000, 'end_ts': 5800},
      ];
      expect(
        strengthDuration(sessions, 0, 10000),
        rhythm_native.strengthDuration(sessions, 0, 10000),
      );
      expect(strengthDuration(sessions, 0, 10000), 50);
    });

    test('ParityCopy formatters stay honest and free of banned jargon', () {
      expect(
        ParityCopy.healthMonitorSummary(withinRangeCount: 5, assessedCount: 5),
        '5/5 metrics within range',
      );
      expect(
        ParityCopy.healthMonitorSummary(
          withinRangeCount: 3,
          assessedCount: 3,
          unavailableLabels: const ['SPO₂', 'TEMP'],
        ),
        '3/3 assessed within range · Unavailable: SPO₂, TEMP',
      );
      expect(ParityCopy.ageDeltaText(-1.4), '1.4 years younger');
      expect(ParityCopy.ageDeltaText(0.0), 'Matches your age');
      expect(ParityCopy.ageDeltaText(2.1), '2.1 years older');
      expect(ParityCopy.ageDeltaText(null), ParityCopy.notEnoughDataYet);
      expect(ParityCopy.paceValueText(-1.0, clamped: true), '≤-1.0×');
      expect(ParityCopy.paceValueText(3.0, clamped: true), '≥3.0×');
      expect(ParityCopy.paceValueText(1.0), '1.0×');
      expect(ParityCopy.durationHoursText(135), '2:15 hrs');

      final banned = RegExp(
        r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
        r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
        r'derived?|MET)\b',
      );
      final src = File('lib/rhythm/parity_copy.dart').readAsStringSync();
      // Check every quoted user-facing string literal in ParityCopy.
      for (final m in RegExp(r'''(?:'([^'\n]+)'|"([^"\n]+)")''').allMatches(src)) {
        final s = m.group(1) ?? m.group(2)!;
        expect(banned.hasMatch(s), isFalse, reason: s);
      }
    });
  });
}
