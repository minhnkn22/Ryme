import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openstrap_edge/compute/derivation_engine.dart';
import 'package:openstrap_edge/compute/profile.dart';
import 'package:openstrap_edge/data/backup_extras.dart';
import 'package:openstrap_edge/data/db.dart';
import 'package:openstrap_edge/data/storage_operation.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/integrations/whoop_api.dart';
import 'package:openstrap_edge/rhythm/whoop_copy.dart';
import 'package:openstrap_edge/state/app_state.dart';
import 'package:openstrap_edge/sync/reset_gate.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SpySecurePlatform extends FlutterSecureStoragePlatform {
  final Map<String, String> store = {};
  final List<String> events = [];
  bool failWrite = false;
  bool failDelete = false;
  String? failDeleteKey;

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => store.containsKey(key);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    events.add('delete:$key');
    if (failDelete && (failDeleteKey == null || failDeleteKey == key)) {
      throw StateError('keychain delete failed');
    }
    store.remove(key);
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    events.add('deleteAll');
    store.clear();
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    events.add('read:$key');
    return store[key];
  }

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(store);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    events.add('write:$key');
    if (failWrite) throw StateError('keychain write failed');
    store[key] = value;
  }
}

Future<int> _pickFreePort() async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close(force: true);
  return port;
}

class _RealHttpOverrides extends HttpOverrides {}

Future<void> _hitLoopbackCallback(Uri authUri, {String code = 'auth_code_1'}) async {
  final redirect = Uri.parse(authUri.queryParameters['redirect_uri']!);
  final state = authUri.queryParameters['state']!;
  final cb = redirect.replace(queryParameters: {'code': code, 'state': state});
  final client = HttpOverrides.runWithHttpOverrides(
    () => HttpClient(),
    _RealHttpOverrides(),
  );
  try {
    final req = await client.getUrl(cb);
    final res = await req.close();
    await res.drain<void>();
    expect(res.statusCode, 200);
  } finally {
    client.close(force: true);
  }
}

Map<String, dynamic> _sampleCycle({
  int id = 101,
  int userId = 42,
  String start = '2026-03-05T22:00:00.000Z',
  String end = '2026-03-06T22:00:00.000Z',
  String tz = '+01:00',
  String scoreState = 'SCORED',
  double strain = 12.3,
  double kj = 8786.4,
  int? stepCount = 9100,
}) => {
  'id': id,
  'user_id': userId,
  'created_at': start,
  'updated_at': end,
  'start': start,
  'end': end,
  'timezone_offset': tz,
  'score_state': scoreState,
  'step_count': ?stepCount,
  if (scoreState == 'SCORED')
    'score': {
      'strain': strain,
      'kilojoule': kj,
      'average_heart_rate': 68,
      'max_heart_rate': 170,
    },
};

Map<String, dynamic> _sampleSleep({
  String id = 'sleep-101',
  int cycleId = 101,
  int userId = 42,
  String start = '2026-03-05T22:00:00.000Z',
  String end = '2026-03-06T06:00:00.000Z',
  String tz = '+01:00',
  bool nap = false,
  String scoreState = 'SCORED',
}) => {
  'id': id,
  'cycle_id': cycleId,
  'user_id': userId,
  'created_at': start,
  'updated_at': end,
  'start': start,
  'end': end,
  'timezone_offset': tz,
  'nap': nap,
  'score_state': scoreState,
  if (scoreState == 'SCORED')
    'score': {
      'stage_summary': {
        'total_in_bed_time_milli': 460 * 60000,
        'total_awake_time_milli': 50 * 60000,
        'total_no_data_time_milli': 0,
        'total_light_sleep_time_milli': 230 * 60000,
        'total_slow_wave_sleep_time_milli': 95 * 60000,
        'total_rem_sleep_time_milli': 85 * 60000,
      },
      'sleep_needed': {
        'baseline_milli': 470 * 60000,
        'need_from_sleep_debt_milli': 40 * 60000,
        'need_from_recent_strain_milli': 10 * 60000,
        'need_from_recent_nap_milli': -20 * 60000,
      },
      'respiratory_rate': 14.2,
      'sleep_performance_percentage': 76,
      'sleep_consistency_percentage': 84,
      'sleep_efficiency_percentage': 89.1,
    },
};

Map<String, dynamic> _sampleRecovery({
  int cycleId = 101,
  String sleepId = 'sleep-101',
  int userId = 42,
  String scoreState = 'SCORED',
  bool calibrating = false,
  double score = 66,
  double rhr = 52,
  double hrv = 78.4,
}) => {
  'cycle_id': cycleId,
  'sleep_id': sleepId,
  'user_id': userId,
  'created_at': '2026-03-06T06:00:00.000Z',
  'updated_at': '2026-03-06T06:05:00.000Z',
  'score_state': scoreState,
  if (scoreState == 'SCORED')
    'score': {
      'user_calibrating': calibrating,
      'recovery_score': score,
      'resting_heart_rate': rhr,
      'hrv_rmssd_milli': hrv,
      'spo2_percentage': 97,
      'skin_temp_celsius': 33.0,
    },
};

Map<String, dynamic> _sampleWorkout({
  String id = 'w-1',
  int userId = 42,
  String start = '2026-03-06T17:00:00.000Z',
  String end = '2026-03-06T17:45:00.000Z',
  String sport = 'Running',
  String scoreState = 'SCORED',
  double strain = 10.5,
  double kj = 1422.56,
  int maxHr = 160,
}) => {
  'id': id,
  'user_id': userId,
  'created_at': start,
  'updated_at': end,
  'start': start,
  'end': end,
  'timezone_offset': '+01:00',
  'sport_name': sport,
  'score_state': scoreState,
  if (scoreState == 'SCORED')
    'score': {
      'strain': strain,
      'kilojoule': kj,
      'max_heart_rate': maxHr,
    },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpDir;
  late FlutterSecureStoragePlatform prevSecure;
  late _SpySecurePlatform spy;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    ResetGate.resetForTest();
    SharedPreferences.setMockInitialValues({});
    prevSecure = FlutterSecureStoragePlatform.instance;
    spy = _SpySecurePlatform();
    FlutterSecureStoragePlatform.instance = spy;
    tmpDir = Directory.systemTemp.createTempSync('whoop_api_test_');
    await LocalDb.close();
    LocalDb.dbName = p.join(tmpDir.path, 'whoop_api.db');
    await LocalDb.instance;
  });

  tearDown(() async {
    ResetGate.resetForTest();
    await LocalDb.close();
    FlutterSecureStoragePlatform.instance = prevSecure;
    try {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('full OAuth authorize, exchange, v2 paged sync, reference read, and disconnect',
      () async {
    final port = await _pickFreePort();
    final redirect = Uri.parse('http://localhost:$port/whoop/callback');
    Uri? seenAuthUri;
    Map<String, String>? seenTokenBody;
    final seenGets = <Uri>[];
    final seenDelays = <Duration>[];
    var revokeCalled = false;

    final client = MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/oauth/oauth2/token') {
        seenTokenBody = req.bodyFields;
        return http.Response(
          jsonEncode({
            'access_token': 'acc_1',
            'refresh_token': 'ref_1',
            'expires_in': 3600,
          }),
          200,
        );
      }
      if (req.method == 'DELETE' && req.url.path == '/developer/v2/user/access') {
        expect(req.headers['Authorization'], 'Bearer acc_1');
        revokeCalled = true;
        return http.Response('', 204);
      }
      if (req.method == 'GET') {
        expect(req.headers['Authorization'], 'Bearer acc_1');
        seenGets.add(req.url);
        switch (req.url.path) {
          case '/developer/v2/cycle':
            final nt = req.url.queryParameters['nextToken'];
            if (nt == null) {
              return http.Response(
                jsonEncode({
                  'records': [
                    _sampleCycle(id: 101),
                    _sampleCycle(
                      id: 102,
                      start: '2026-03-06T22:00:00.000Z',
                      end: '2026-03-07T22:00:00.000Z',
                      scoreState: 'PENDING_SCORE',
                      stepCount: null,
                    ),
                  ],
                  'next_token': 'page_2_tok',
                }),
                200,
              );
            }
            expect(nt, 'page_2_tok');
            return http.Response(
              jsonEncode({'records': const [], 'next_token': null}),
              200,
            );
          case '/developer/v2/recovery':
            return http.Response(
              jsonEncode({'records': [_sampleRecovery(cycleId: 101)]}),
              200,
            );
          case '/developer/v2/activity/sleep':
            return http.Response(
              jsonEncode({
                'records': [
                  _sampleSleep(id: 'sleep-101', cycleId: 101),
                  _sampleSleep(
                    id: 'nap-1',
                    cycleId: 101,
                    start: '2026-03-06T12:00:00.000Z',
                    end: '2026-03-06T12:30:00.000Z',
                    nap: true,
                  ),
                ],
              }),
              200,
            );
          case '/developer/v2/activity/workout':
            return http.Response(
              jsonEncode({
                'records': [
                  _sampleWorkout(id: 'w-1'),
                  _sampleWorkout(
                    id: 'w-pending',
                    start: '2026-03-06T19:00:00.000Z',
                    scoreState: 'PENDING_SCORE',
                  ),
                ],
              }),
              200,
            );
        }
      }
      return http.Response('not found', 404);
    });

    final now = DateTime.utc(2026, 3, 8, 12);
    final api = WhoopApi(
      client: client,
      now: () => now,
      delay: (d) async => seenDelays.add(d),
    );
    await api.saveClient('cid_1', 'csec_1', redirectUri: redirect);
    expect(api.configured, isTrue);
    expect(api.connected, isFalse);

    await api.connect((authUri) async {
      seenAuthUri = authUri;
      unawaited(_hitLoopbackCallback(authUri));
      return true;
    });

    // Verify authorize URL shape and 8-char state (no client_secret leaked).
    expect(seenAuthUri!.host, 'api.prod.whoop.com');
    expect(seenAuthUri!.path, '/oauth/oauth2/auth');
    expect(seenAuthUri!.queryParameters['response_type'], 'code');
    expect(seenAuthUri!.queryParameters['client_id'], 'cid_1');
    expect(seenAuthUri!.queryParameters['redirect_uri'], redirect.toString());
    expect(seenAuthUri!.queryParameters['scope'], WhoopApi.scopes);
    expect(seenAuthUri!.queryParameters['state']!.length, 8);
    expect(seenAuthUri!.queryParameters.containsKey('client_secret'), isFalse);

    // Verify form-encoded token exchange body.
    expect(seenTokenBody, {
      'grant_type': 'authorization_code',
      'code': 'auth_code_1',
      'redirect_uri': redirect.toString(),
      'client_id': 'cid_1',
      'client_secret': 'csec_1',
    });
    expect(api.connected, isTrue);
    expect(api.authFailed, isFalse);

    final app = AppState();
    addTearDown(app.dispose);
    final result = await api.sync(app);
    expect(result.days, 1);
    expect(result.workouts, 1);
    expect(api.lastSync, isNotNull);

    // Verify all 4 v2 paths and two-page pagination + 700ms pacing.
    expect(
      seenGets.map((u) => u.path).toList(),
      [
        '/developer/v2/cycle',
        '/developer/v2/cycle',
        '/developer/v2/recovery',
        '/developer/v2/activity/sleep',
        '/developer/v2/activity/workout',
      ],
    );
    expect(seenDelays, everyElement(const Duration(milliseconds: 700)));
    expect(seenGets.first.queryParameters['limit'], '25');
    // First sync starts 180 days before upper bound.
    expect(
      DateTime.parse(seenGets.first.queryParameters['start']!),
      now.subtract(const Duration(days: 180)),
    );

    // Reference row written with steps, while day_result has no steps.
    final refs = await LocalDb.rymeWhoopRef();
    expect(refs, hasLength(1));
    expect(refs.single['date'], '2026-03-06');
    expect(refs.single['channel'], 'api');
    final refJson = jsonDecode(refs.single['json'] as String) as Map;
    expect(refJson['steps'], 9100);
    expect(refJson['recovery'], 66);

    // Zero SharedPreferences keys written by WhoopApi.
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.contains('whoop_api')),
      isEmpty,
    );

    // Disconnect calls revoke and clears credential key while keeping imported data.
    await api.disconnect();
    expect(revokeCalled, isTrue);
    expect(api.connected, isFalse);
    expect(api.configured, isFalse);
    expect(spy.store.containsKey('whoop_api_creds'), isFalse);
    expect(await LocalDb.dayResult('2026-03-06'), isNotNull);
  });

  test('401 triggers single refresh persisted BEFORE retry uses new token',
      () async {
    var tokenRefreshCalls = 0;
    var cycleCalls = 0;

    final client = MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/oauth/oauth2/token') {
        tokenRefreshCalls++;
        spy.events.add('http:refresh:$tokenRefreshCalls');
        expect(req.bodyFields['grant_type'], 'refresh_token');
        expect(req.bodyFields['refresh_token'], 'ref_old');
        expect(req.bodyFields['scope'], 'offline');
        return http.Response(
          jsonEncode({
            'access_token': 'acc_new',
            'refresh_token': 'ref_new',
            'expires_in': 3600,
          }),
          200,
        );
      }
      if (req.url.path == '/developer/v2/cycle') {
        cycleCalls++;
        spy.events.add('http:cycle:${req.headers['Authorization']}');
        if (req.headers['Authorization'] == 'Bearer acc_old') {
          return http.Response('{"error":"unauthorized"}', 401);
        }
        return http.Response(jsonEncode({'records': [_sampleCycle()]}), 200);
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    final now = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc_old',
      'refresh_token': 'ref_old',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
      'auth_failed': false,
    });

    final api = WhoopApi(
      client: client,
      now: () => now,
      delay: (_) async {},
    );
    await api.load();
    spy.events.clear();

    final app = AppState();
    addTearDown(app.dispose);
    await api.sync(app);

    expect(tokenRefreshCalls, 1);
    expect(cycleCalls, 2);
    final writeIdx = spy.events.indexOf('write:whoop_api_creds');
    final retryIdx = spy.events.indexOf('http:cycle:Bearer acc_new');
    expect(writeIdx, greaterThan(-1));
    expect(retryIdx, greaterThan(writeIdx),
        reason: 'rotated refresh token must be saved before using new access token');

    final persisted = jsonDecode(spy.store['whoop_api_creds']!) as Map;
    expect(persisted['refresh_token'], 'ref_new');
    expect(persisted['access_token'], 'acc_new');
  });

  test('invalid_grant sets authFailed, keeps data, and blocks maybeAutoSync',
      () async {
    await LocalDb.putDayResult(
      dayId: '2026-03-01',
      algoVersion: 1,
      source: 'whoop_export',
      payloadJson: '{"date":"2026-03-01","source":"whoop_export","imported":true}',
      windowJson: '{}',
      series: const {'readiness': 70},
    );

    var refreshHits = 0;
    final client = MockClient((req) async {
      if (req.url.path == '/oauth/oauth2/token') {
        refreshHits++;
        return http.Response(jsonEncode({'error': 'invalid_grant'}), 400);
      }
      return http.Response('{"error":"unauthorized"}', 401);
    });

    final now = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc_dead',
      'refresh_token': 'ref_dead',
      'expires_at_ms': now.subtract(const Duration(minutes: 5)).millisecondsSinceEpoch,
      'auth_failed': false,
    });

    final api = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    await expectLater(api.sync(app), throwsA(isA<WhoopApiException>()));
    expect(api.authFailed, isTrue);
    expect(await LocalDb.dayResult('2026-03-01'), isNotNull);

    // Reloading preserves authFailed and keeps maybeAutoSync silent.
    final api2 = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await api2.load();
    expect(api2.authFailed, isTrue);
    final beforeHits = refreshHits;
    await api2.maybeAutoSync(app);
    expect(refreshHits, beforeHits);
  });

  test('429 waits using X-RateLimit-Reset seconds and retries', () async {
    var cycleAttempts = 0;
    final waits = <Duration>[];
    final client = MockClient((req) async {
      if (req.url.path == '/developer/v2/cycle') {
        cycleAttempts++;
        if (cycleAttempts == 1) {
          return http.Response(
            '{"message":"rate limit"}',
            429,
            headers: {'X-RateLimit-Reset': '17'},
          );
        }
        return http.Response(jsonEncode({'records': [_sampleCycle()]}), 200);
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    final now = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });

    final api = WhoopApi(
      client: client,
      now: () => now,
      delay: (d) async => waits.add(d),
    );
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    await api.sync(app);
    expect(cycleAttempts, 2);
    expect(waits, contains(const Duration(seconds: 17)));
  });

  test('72h cursor overlap, older history preserves forward cursor, and 6h auto-sync throttle',
      () async {
    final seenRanges = <(String, String)>[];
    final client = MockClient((req) async {
      if (req.url.path == '/developer/v2/cycle') {
        seenRanges.add((
          req.url.queryParameters['start']!,
          req.url.queryParameters['end']!,
        ));
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    var clock = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': clock.add(const Duration(days: 30)).millisecondsSinceEpoch,
    });

    final api = WhoopApi(client: client, now: () => clock, delay: (_) async {});
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    // 1. First sync: 180d back from clock.
    await api.sync(app);
    final t0 = clock;
    expect(DateTime.parse(seenRanges.last.$1), t0.subtract(const Duration(days: 180)));
    expect(DateTime.parse(seenRanges.last.$2), t0);

    // 2. Older history sync: 180d before oldest start, WITHOUT moving forward cursor.
    clock = clock.add(const Duration(hours: 2));
    await api.sync(app, older: true);
    expect(DateTime.parse(seenRanges.last.$2), t0.subtract(const Duration(days: 180)));
    expect(DateTime.parse(seenRanges.last.$1), t0.subtract(const Duration(days: 360)));

    // 3. Auto-sync within 6h is throttled.
    final countBefore = seenRanges.length;
    clock = clock.add(const Duration(hours: 3));
    await api.maybeAutoSync(app);
    expect(seenRanges.length, countBefore);

    // 4. After 6h from lastSync, auto-sync runs and resumes 72h before t0!
    clock = clock.add(const Duration(hours: 4));
    await api.maybeAutoSync(app);
    expect(seenRanges.length, countBefore + 1);
    expect(DateTime.parse(seenRanges.last.$1), t0.subtract(const Duration(hours: 72)));
    expect(DateTime.parse(seenRanges.last.$2), clock);
  });

  test('failed maybeAutoSync is also throttled for 6 hours', () async {
    var hits = 0;
    final client = MockClient((req) async {
      hits++;
      return http.Response('server error', 500);
    });

    var clock = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': clock.add(const Duration(days: 10)).millisecondsSinceEpoch,
    });

    final api = WhoopApi(client: client, now: () => clock, delay: (_) async {});
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    await api.maybeAutoSync(app);
    expect(hits, 1);

    clock = clock.add(const Duration(hours: 3));
    await api.maybeAutoSync(app);
    expect(hits, 1, reason: 'failed foreground attempt must throttle for 6h');

    clock = clock.add(const Duration(hours: 4));
    await api.maybeAutoSync(app);
    expect(hits, 2);
  });

  test('concurrent sync calls coalesce single-flight and refresh only fires once',
      () async {
    final refreshGate = Completer<void>();
    var refreshCalls = 0;
    final client = MockClient((req) async {
      if (req.url.path == '/oauth/oauth2/token') {
        refreshCalls++;
        await refreshGate.future;
        return http.Response(
          jsonEncode({
            'access_token': 'acc_fresh',
            'refresh_token': 'ref_fresh',
            'expires_in': 3600,
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    final now = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc_exp',
      'refresh_token': 'ref_exp',
      'expires_at_ms': now.subtract(const Duration(seconds: 5)).millisecondsSinceEpoch,
    });

    final api = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    final f1 = api.sync(app);
    final f2 = api.sync(app);
    expect(identical(f1, f2), isTrue);
    refreshGate.complete();
    await Future.wait([f1, f2]);
    expect(refreshCalls, 1);
  });

  test('repeating next_token aborts without advancing cursor', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/developer/v2/cycle') {
        return http.Response(
          jsonEncode({'records': [_sampleCycle()], 'next_token': 'loop_tok'}),
          200,
        );
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    final now = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });

    final api = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    await expectLater(api.sync(app), throwsA(isA<WhoopApiException>()));
    final persisted = jsonDecode(spy.store['whoop_api_creds']!) as Map;
    expect(persisted['cursor_end_iso'], isNull);
  });

  test('incomplete or unattributed pages leave the cursor untouched', () async {
    final now = DateTime.utc(2026, 3, 8, 12);
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'access_token': 'acc',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    final app = AppState();
    addTearDown(app.dispose);
    for (final page in [
      <String, dynamic>{},
      {'records': [_sampleCycle()..remove('user_id')]},
      {'records': [_sampleCycle()], 'next_token': 123},
    ]) {
      final api = WhoopApi(
        client: MockClient((_) async => http.Response(jsonEncode(page), 200)),
        now: () => now,
        delay: (_) async {},
      );
      await expectLater(api.sync(app), throwsA(isA<WhoopApiException>()));
      expect(api.lastSync, isNull);
      expect(jsonDecode(spy.store['whoop_api_creds']!)['cursor_end_iso'], isNull);
      expect(await LocalDb.rymeWhoopRef(), isEmpty);
    }
  });

  test('conflicting recovery IDs never join a different sleep', () {
    for (final recovery in [
      _sampleRecovery(sleepId: 'other-night'),
      _sampleRecovery(cycleId: 999),
    ]) {
      final mapped = WhoopImporter.mapApiRecords(
        cycles: [_sampleCycle()],
        recoveries: [recovery],
        sleeps: [_sampleSleep()],
        workouts: const [],
      );
      expect(mapped.days.values.single['asleepMin'], isNotNull);
      expect(mapped.days.values.single['recovery'], isNull);
    }
  });

  test('mixed accounts rejected both within a batch and across disconnect',
      () async {
    final now = DateTime.utc(2026, 3, 8, 12);
    // 1. Multiple user_ids inside one sync batch -> refused, zero writes.
    final mixClient = MockClient((req) async {
      if (req.url.path == '/developer/v2/cycle') {
        return http.Response(
          jsonEncode({'records': [_sampleCycle(userId: 100)]}),
          200,
        );
      }
      if (req.url.path == '/developer/v2/recovery') {
        return http.Response(
          jsonEncode({'records': [_sampleRecovery(userId: 200)]}),
          200,
        );
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });

    final apiMix = WhoopApi(client: mixClient, now: () => now, delay: (_) async {});
    await apiMix.load();
    final app = AppState();
    addTearDown(app.dispose);

    await expectLater(
      apiMix.sync(app),
      throwsA(
        isA<WhoopApiException>().having(
          (e) => e.message,
          'message',
          contains('more than one account'),
        ),
      ),
    );
    expect(await LocalDb.dayResult('2026-03-06'), isNull);

    // 2. Sync user 42, disconnect, reconnect user 99 -> refused!
    var activeUser = 42;
    final switchClient = MockClient((req) async {
      if (req.method == 'DELETE') return http.Response('', 204);
      if (req.url.path == '/developer/v2/cycle') {
        return http.Response(
          jsonEncode({'records': [_sampleCycle(userId: activeUser)]}),
          200,
        );
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    final api = WhoopApi(client: switchClient, now: () => now, delay: (_) async {});
    await api.load();
    spy.failWrite = true;
    await expectLater(api.sync(app), throwsA(isA<StateError>()));
    expect(await LocalDb.dayResult('2026-03-06'), isNull);
    expect(await LocalDb.rymeWhoopRef(), isEmpty);
    spy.failWrite = false;
    await api.sync(app);
    expect(await LocalDb.dayResult('2026-03-06'), isNotNull);

    await api.disconnect();
    // Account binding survives disconnect.
    expect(spy.store.containsKey('whoop_api_history_user'), isTrue);
    final before = await LocalDb.storeIdentity();
    await LocalDb.deleteDays({'2026-03-01'});
    expect(await LocalDb.storeIdentity(), isNot(before));

    activeUser = 99;
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc2',
      'refresh_token': 'ref2',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    await api.load();
    await expectLater(
      api.sync(app),
      throwsA(
        isA<WhoopApiException>().having(
          (e) => e.message,
          'message',
          contains('does not match'),
        ),
      ),
    );

    // 3. Full wipe clears historical account binding too.
    await api.resetForWipe();
    expect(spy.store, isEmpty);
  });

  test('disconnect reports revoke failure and delete failure while clearing state',
      () async {
    final now = DateTime.utc(2026, 3, 8, 12);
    final failingRevoke = MockClient((req) async => http.Response('err', 503));
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });

    final api = WhoopApi(client: failingRevoke, now: () => now);
    await api.load();
    await expectLater(
      api.disconnect(),
      throwsA(
        isA<WhoopApiException>().having(
          (e) => e.message,
          'message',
          contains('revoke'),
        ),
      ),
    );
    expect(api.connected, isFalse);
    expect(spy.store.containsKey('whoop_api_creds'), isFalse);

    // Keychain delete failure still clears live state and throws.
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    await api.load();
    spy.failDelete = true;
    await expectLater(
      api.disconnect(),
      throwsA(
        isA<WhoopApiException>().having(
          (e) => e.message,
          'message',
          contains('secure storage'),
        ),
      ),
    );
    expect(api.connected, isFalse);
  });

  test('resetForWipe aborts in-flight HTTP, never waits on storage lock, and propagates delete errors',
      () async {
    final now = DateTime.utc(2026, 3, 8, 12);
    final httpStarted = Completer<void>();
    final httpRelease = Completer<void>();

    final client = MockClient((req) async {
      if (!httpStarted.isCompleted) httpStarted.complete();
      await httpRelease.future;
      return http.Response(jsonEncode({'records': [_sampleCycle()]}), 200);
    });

    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc',
      'refresh_token': 'ref',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    spy.store['whoop_api_history_user'] = jsonEncode({'user_id': '42'});

    final api = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await api.load();
    final app = AppState();
    addTearDown(app.dispose);

    // Hold storage operation externally to prove resetForWipe never deadlocks on it.
    final holdStorage = Completer<void>();
    final holder = withStorageOperation(() => holdStorage.future);

    final syncFuture = api.sync(app);
    await httpStarted.future;

    // Trigger resetForWipe while storage lock is held AND HTTP is in flight.
    await api.resetForWipe();
    expect(api.connected, isFalse);
    expect(spy.store, isEmpty);

    httpRelease.complete();
    holdStorage.complete();
    await holder;

    await expectLater(syncFuture, throwsA(isA<WhoopApiException>()));
    expect(await LocalDb.dayResult('2026-03-06'), isNull);

    // Propagates Keychain delete failure while still deleting the second key.
    spy.store['whoop_api_creds'] = '{}';
    spy.store['whoop_api_history_user'] = '{}';
    spy.failDelete = true;
    spy.failDeleteKey = 'whoop_api_creds';
    await expectLater(api.resetForWipe(), throwsA(isA<StateError>()));
    expect(spy.store.containsKey('whoop_api_history_user'), isFalse);
  });

  test('backup exclusion registers whoop_api.dart and locked copy has no banned jargon',
      () {
    expect(kSecretsNotBackedUp, contains('lib/integrations/whoop_api.dart'));

    final jargon = RegExp(
      r'\b(Readiness|readiness|RMSSD|SDNN|TRIMP|baselines?|Baselines?|'
      r'z-scores?|percentiles?|Baevsky|Lipponen|Tarvainen|Keytel|Mifflin|'
      r'derived?|MET)\b',
    );
    final allText = [
      ...WhoopCopy.allStrings,
      WhoopCopy.lastSyncText(null),
      WhoopCopy.lastSyncText(
        DateTime(2026, 3, 8, 11, 45),
        now: DateTime(2026, 3, 8, 12, 0),
      ),
      WhoopCopy.syncResultText(days: 3, workouts: 2, skippedExistingDays: 1),
      WhoopCopy.syncProgressText(5),
      WhoopCopy.portBusyError(8719),
      WhoopCopy.httpError(502),
    ];
    final hits = [
      for (final s in allText)
        if (jargon.hasMatch(s)) '$s -> ${jargon.firstMatch(s)!.group(0)}',
    ];
    expect(hits, isEmpty);
  });

  test('cursor does not advance when finalizeImport fails and refresh write failure blocks token use',
      () async {
    final now = DateTime.utc(2026, 3, 8, 12);
    final apiGets = <String>[];
    final client = MockClient((req) async {
      if (req.url.path == '/oauth/oauth2/token') {
        return http.Response(
          jsonEncode({
            'access_token': 'acc_unsaved',
            'refresh_token': 'ref_unsaved',
            'expires_in': 3600,
          }),
          200,
        );
      }
      apiGets.add('${req.url.path}:${req.headers['Authorization']}');
      if (req.url.path == '/developer/v2/cycle') {
        return http.Response(jsonEncode({'records': [_sampleCycle()]}), 200);
      }
      return http.Response(jsonEncode({'records': const []}), 200);
    });

    // 1. Keychain write failure during refresh must stop before using new token.
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc_exp',
      'refresh_token': 'ref_exp',
      'expires_at_ms': now.subtract(const Duration(seconds: 10)).millisecondsSinceEpoch,
    });
    spy.failWrite = true;
    final apiFailSave = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await apiFailSave.load();
    final app = _FinalizeFailingAppState();
    addTearDown(app.dispose);
    await expectLater(apiFailSave.sync(app), throwsA(isA<StateError>()));
    expect(apiGets, isEmpty,
        reason: 'new access token must never be used if refresh save failed');

    // 2. Finalize error keeps cursor unadvanced.
    spy.failWrite = false;
    spy.store['whoop_api_creds'] = jsonEncode({
      'client_id': 'cid',
      'client_secret': 'csec',
      'redirect_uri': 'http://localhost:8719/whoop/callback',
      'access_token': 'acc_ok',
      'refresh_token': 'ref_ok',
      'expires_at_ms': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    });
    final api = WhoopApi(client: client, now: () => now, delay: (_) async {});
    await api.load();
    final res = await api.sync(app);
    expect(res.days, 1);
    expect(res.finalizeError, isNotNull);
    final persisted = jsonDecode(spy.store['whoop_api_creds']!) as Map;
    expect(persisted['cursor_end_iso'], isNull);
    expect(api.lastSync, isNull);
  });
}

class _FinalizeFailingAppState extends AppState {
  @override
  Future<WhoopImportResult> runWhoopImport(
    Future<WhoopImportResult> Function(DerivationEngine engine, Profile profile)
    body,
  ) async {
    final res = await body(DerivationEngine(), const Profile());
    return WhoopImportResult(
      res.days,
      res.workouts,
      res.skippedExistingDays,
      res.unrecognisedFiles,
      res.failedFiles,
      StateError('simulated cross-day finalize failure'),
    );
  }
}
