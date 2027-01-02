// WHOOP Developer API v2 OAuth client and history syncer (Slice E2).
//
// Bring-your-own developer app: client_id, client_secret, OAuth tokens,
// sync cursor, and linked account identifier stay exclusively in
// FlutterSecureStorage (never SharedPreferences, SQLite, backups, or logs).
// All data endpoints target WHOOP API v2 exclusively.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../data/db.dart';
import '../import/whoop_import.dart';
import '../rhythm/whoop_copy.dart';
import '../state/app_state.dart';
import '../sync/reset_gate.dart';
import 'oauth_loopback.dart';

/// Local-only wipe hook invoked by `AppState._resetAllDataLocked`.
/// Cancels any active sign-in, invalidates in-flight work, and clears secure
/// storage even while offline without waiting on `withStorageOperation`.
Future<void> resetWhoopForWipe() => WhoopApi.instance.resetForWipe();

/// User-facing WHOOP Developer API error. Never carries raw secrets, codes,
/// callback query parameters, or response bodies.
class WhoopApiException implements Exception {
  final String message;
  WhoopApiException(this.message);
  @override
  String toString() => message;
}

class _WhoopClientConfig {
  final String id;
  final String secret;
  final Uri redirectUri;
  const _WhoopClientConfig({
    required this.id,
    required this.secret,
    required this.redirectUri,
  });
}

class _WhoopTokens {
  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAtUtc;
  const _WhoopTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAtUtc,
  });
}

/// WHOOP Developer API v2 client: bring-your-own OAuth app, single-flight
/// rotating refresh token persisted before use, v2 paged collection sync into
/// [WhoopImporter.importRecords], foreground auto-sync throttling, and clean
/// disconnect / local wipe semantics.
class WhoopApi extends ChangeNotifier {
  static final WhoopApi instance = WhoopApi();

  static const _apple = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );
  static const _macos = MacOsOptions(
    accessibility: KeychainAccessibility.first_unlock,
  );

  static const _kCreds = 'whoop_api_creds';
  static const _kHistoryUser = 'whoop_api_history_user';

  static final Uri defaultRedirectUri = Uri.parse(
    'http://localhost:8719/whoop/callback',
  );
  static const String scopes =
      'read:recovery read:cycles read:sleep read:workout offline';
  static const int stateLength = 8;

  static const String _authBase = 'https://api.prod.whoop.com/oauth/oauth2';
  static const String _apiBase = 'https://api.prod.whoop.com/developer/v2';

  static const Duration _httpTimeout = Duration(seconds: 30);
  static const Duration _pagePacing = Duration(milliseconds: 700);
  static const Duration _autoSyncCooldown = Duration(hours: 6);
  static const Duration _firstSyncWindow = Duration(days: 180);
  static const Duration _cursorOverlap = Duration(hours: 72);
  static const Duration _pendingHoldCap = Duration(days: 7);
  static const Duration _refreshSkew = Duration(seconds: 60);
  static const int _pageLimit = 25;
  static const int _maxPagesPerCollection = 400;
  static const int _maxRateLimitRetries = 3;
  static const int _maxRateLimitWaitSec = 120;
  static const int _defaultRateLimitWaitSec = 5;

  final http.Client _http;
  final FlutterSecureStorage _secure;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  final LoopbackAuth Function(Uri)? _authFactory;

  _WhoopClientConfig? _client;
  _WhoopTokens? _tokens;
  DateTime? _cursorEndUtc;
  DateTime? _oldestStartUtc;
  DateTime? _lastSync;
  DateTime? _lastAutoAttempt;
  bool _authFailed = false;
  bool _syncing = false;
  bool _loaded = false;

  // Generation counters: bumped on sign-in, disconnect, and reset so stale
  // loads, token refreshes, or syncs can never overwrite newer state.
  int _authGen = 0;
  int _connGen = 0;

  LoopbackAuth? _signIn;
  Future<String>? _refreshInFlight;
  Future<WhoopImportResult>? _syncInFlight;
  Future<void> _storeTail = Future.value();

  WhoopApi({
    http.Client? client,
    FlutterSecureStorage? storage,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
    LoopbackAuth Function(Uri)? authFactory,
  }) : _http = client ?? http.Client(),
       _secure = storage ?? const FlutterSecureStorage(),
       _now = now ?? DateTime.now,
       _delay = delay ?? Future<void>.delayed,
       _authFactory = authFactory;

  bool get configured => _client != null;
  bool get connected => _client != null && _tokens != null;
  bool get authFailed => _authFailed;
  bool get syncing => _syncing;
  DateTime? get lastSync => _lastSync;
  Uri get redirectUri => _client?.redirectUri ?? defaultRedirectUri;

  /// Non-secret client ID for prefilling the setup form (never exposes secret).
  String? get clientId => _client?.id;

  /// Validates a WHOOP loopback callback URI. Only `http://localhost:<port>/<path>`
  /// and `http://127.0.0.1:<port>/<path>` with explicit port 1–65535 and no
  /// userinfo, query, or fragment are accepted.
  static Uri validateRedirectUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final validHost = host == 'localhost' || host == '127.0.0.1';
    final validPort = uri.hasPort && uri.port >= 1 && uri.port <= 65535;
    final validPath = uri.path.isNotEmpty && uri.path.startsWith('/');
    if (scheme != 'http' ||
        !validHost ||
        !validPort ||
        !validPath ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw WhoopApiException(WhoopCopy.errInvalidRedirectUri);
    }
    return Uri(scheme: 'http', host: host, port: uri.port, path: uri.path);
  }

  /// Loads saved credentials, tokens and cursor from secure storage.
  Future<void> load() async {
    final gen = _authGen;
    try {
      final raw = await _serialStore(() => _secure.read(
        key: _kCreds,
        iOptions: _apple,
        mOptions: _macos,
      ));
      if (gen != _authGen || (_syncing && _loaded)) return;
      if (raw != null && raw.isNotEmpty) {
        _parseCredsRecord(raw);
      }
      _loaded = true;
      notifyListeners();
    } catch (_) {
      // Leave state untouched so a later retry can load once storage unlocks.
    }
  }

  void _parseCredsRecord(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return;
    final id = (decoded['client_id'] as String?)?.trim() ?? '';
    final secret = (decoded['client_secret'] as String?)?.trim() ?? '';
    if (id.isEmpty || secret.isEmpty) return;

    Uri redir = defaultRedirectUri;
    final rawRedir = decoded['redirect_uri'];
    if (rawRedir is String && rawRedir.isNotEmpty) {
      final parsed = Uri.tryParse(rawRedir);
      if (parsed != null) {
        try {
          redir = validateRedirectUri(parsed);
        } catch (_) {}
      }
    }
    _client = _WhoopClientConfig(id: id, secret: secret, redirectUri: redir);

    final access = (decoded['access_token'] as String?)?.trim() ?? '';
    final refresh = (decoded['refresh_token'] as String?)?.trim();
    final expMs = (decoded['expires_at_ms'] as num?)?.toInt();
    if (access.isNotEmpty && expMs != null) {
      _tokens = _WhoopTokens(
        accessToken: access,
        refreshToken: (refresh != null && refresh.isNotEmpty) ? refresh : null,
        expiresAtUtc: DateTime.fromMillisecondsSinceEpoch(expMs, isUtc: true),
      );
    } else {
      _tokens = null;
    }

    _cursorEndUtc = _tryParseUtc(decoded['cursor_end_iso']);
    _oldestStartUtc = _tryParseUtc(decoded['oldest_start_iso']);
    final lastMs = (decoded['last_sync_ms'] as num?)?.toInt();
    _lastSync = lastMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(lastMs);
    _authFailed = decoded['auth_failed'] == true;
  }

  static DateTime? _tryParseUtc(Object? raw) =>
      raw is String && raw.isNotEmpty ? DateTime.tryParse(raw)?.toUtc() : null;

  Map<String, Object?> _encodeCredsPayload({
    required _WhoopClientConfig client,
    required _WhoopTokens? tokens,
    required DateTime? cursorEndUtc,
    required DateTime? oldestStartUtc,
    required DateTime? lastSync,
    required bool authFailed,
  }) => {
    'client_id': client.id,
    'client_secret': client.secret,
    'redirect_uri': client.redirectUri.toString(),
    if (tokens != null) 'access_token': tokens.accessToken,
    if (tokens?.refreshToken != null) 'refresh_token': tokens!.refreshToken,
    if (tokens != null)
      'expires_at_ms': tokens.expiresAtUtc.millisecondsSinceEpoch,
    if (cursorEndUtc != null)
      'cursor_end_iso': cursorEndUtc.toUtc().toIso8601String(),
    if (oldestStartUtc != null)
      'oldest_start_iso': oldestStartUtc.toUtc().toIso8601String(),
    if (lastSync != null) 'last_sync_ms': lastSync.millisecondsSinceEpoch,
    'auth_failed': authFailed,
  };

  Future<T> _serialStore<T>(Future<T> Function() action) {
    final next = _storeTail.then((_) => action());
    _storeTail = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _persistCredsIfCurrent({
    required int expectedAuthGen,
    required _WhoopClientConfig client,
    required _WhoopTokens? tokens,
    required DateTime? cursorEndUtc,
    required DateTime? oldestStartUtc,
    required DateTime? lastSync,
    required bool authFailed,
    bool Function()? live,
  }) => _serialStore(() async {
    if (expectedAuthGen != _authGen || (live != null && !live())) {
      throw WhoopApiException(WhoopCopy.errSignInCancelled);
    }
    final payload = jsonEncode(
      _encodeCredsPayload(
        client: client,
        tokens: tokens,
        cursorEndUtc: cursorEndUtc,
        oldestStartUtc: oldestStartUtc,
        lastSync: lastSync,
        authFailed: authFailed,
      ),
    );
    await _secure.write(
      key: _kCreds,
      value: payload,
      iOptions: _apple,
      mOptions: _macos,
    );
    if (expectedAuthGen != _authGen || (live != null && !live())) {
      throw WhoopApiException(WhoopCopy.errSignInCancelled);
    }
  });

  /// Saves the user's own WHOOP Developer App Client ID, Client Secret, and
  /// optional custom loopback callback URI in secure storage.
  Future<void> saveClient(
    String id,
    String secret, {
    Uri? redirectUri,
  }) async {
    final cleanId = id.trim();
    final cleanSecret = secret.trim();
    if (cleanId.isEmpty || cleanSecret.isEmpty) {
      throw WhoopApiException(WhoopCopy.errMissingClient);
    }
    final validated = validateRedirectUri(redirectUri ?? defaultRedirectUri);
    final nextClient = _WhoopClientConfig(
      id: cleanId,
      secret: cleanSecret,
      redirectUri: validated,
    );
    final sameClient = _client != null &&
        _client!.id == nextClient.id &&
        _client!.secret == nextClient.secret &&
        _client!.redirectUri == nextClient.redirectUri;
    final nextTokens = sameClient ? _tokens : null;
    final nextAuthFailed = sameClient ? _authFailed : false;
    final gen = ++_authGen;
    if (!sameClient) _connGen++;

    await _persistCredsIfCurrent(
      expectedAuthGen: gen,
      client: nextClient,
      tokens: nextTokens,
      cursorEndUtc: _cursorEndUtc,
      oldestStartUtc: _oldestStartUtc,
      lastSync: _lastSync,
      authFailed: nextAuthFailed,
    );
    _client = nextClient;
    _tokens = nextTokens;
    _authFailed = nextAuthFailed;
    _loaded = true;
    notifyListeners();
  }

  /// Ends a sign-in still waiting on the in-app browser or token exchange.
  void cancelSignIn() {
    _signIn?.cancel();
    _signIn = null;
  }

  /// Runs the WHOOP OAuth2 authorization code sign-in using [LoopbackAuth]
  /// with an 8-character `state`, exchanges the authorization code for tokens,
  /// and persists them in secure storage before marking connected.
  Future<void> connect(Future<bool> Function(Uri) open) async {
    final client = _client;
    if (client == null) {
      throw WhoopApiException(WhoopCopy.errNotConfigured);
    }
    final validated = validateRedirectUri(client.redirectUri);

    _signIn?.cancel();
    final attempt = _signIn = _authFactory != null
        ? _authFactory(validated)
        : LoopbackAuth(
            host: validated.host,
            path: validated.path,
            port: validated.port,
            stateLength: stateLength,
          );
    final startGen = _authGen;

    final LoopbackResult got;
    try {
      got = await attempt.run(
        open: open,
        authorize: (redirect, state, _) =>
            Uri.parse('$_authBase/auth').replace(
              queryParameters: {
                'response_type': 'code',
                'client_id': client.id,
                'redirect_uri': redirect,
                'scope': scopes,
                'state': state,
              },
            ),
      );
    } on OAuthException catch (e) {
      // Never echo the provider's callback query in an error.
      throw WhoopApiException(e.message.startsWith('Sign-in failed:')
          ? WhoopCopy.errTokenExchangeFailed
          : e.message);
    }

    if (!identical(_signIn, attempt) || startGen != _authGen) {
      throw WhoopApiException(WhoopCopy.errSignInCancelled);
    }

    final res = await _sendHttp(
      () => _http.post(
        Uri.parse('$_authBase/token'),
        body: {
          'grant_type': 'authorization_code',
          'code': got.code,
          'redirect_uri': got.redirectUri,
          'client_id': client.id,
          'client_secret': client.secret,
        },
      ),
    );

    if (!identical(_signIn, attempt) || startGen != _authGen) {
      throw WhoopApiException(WhoopCopy.errSignInCancelled);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw WhoopApiException(WhoopCopy.errTokenExchangeFailed);
    }

    final tokens = _parseTokenResponse(res.body);
    await _persistCredsIfCurrent(
      expectedAuthGen: startGen,
      client: client,
      tokens: tokens,
      cursorEndUtc: _cursorEndUtc,
      oldestStartUtc: _oldestStartUtc,
      lastSync: _lastSync,
      authFailed: false,
      live: () => identical(_signIn, attempt),
    );

    _authGen++;
    _connGen++;
    _tokens = tokens;
    _authFailed = false;
    _lastAutoAttempt = null;
    if (identical(_signIn, attempt)) _signIn = null;
    notifyListeners();
  }

  _WhoopTokens _parseTokenResponse(
    String body, {
    String? fallbackRefreshToken,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      throw WhoopApiException(WhoopCopy.errTokenExchangeFailed);
    }
    if (decoded is! Map) {
      throw WhoopApiException(WhoopCopy.errTokenExchangeFailed);
    }
    final access = (decoded['access_token'] as String?)?.trim() ?? '';
    if (access.isEmpty) {
      throw WhoopApiException(WhoopCopy.errTokenExchangeFailed);
    }
    final rawRefresh = (decoded['refresh_token'] as String?)?.trim();
    final refresh = (rawRefresh != null && rawRefresh.isNotEmpty)
        ? rawRefresh
        : fallbackRefreshToken;
    final expiresInRaw = decoded['expires_in'];
    final expiresInSec = (expiresInRaw is num && expiresInRaw.isFinite && expiresInRaw > 0)
        ? expiresInRaw.toInt()
        : 3600;
    return _WhoopTokens(
      accessToken: access,
      refreshToken: refresh,
      expiresAtUtc: _now().toUtc().add(Duration(seconds: expiresInSec)),
    );
  }

  Future<http.Response> _sendHttp(Future<http.Response> Function() run) async {
    try {
      return await run().timeout(_httpTimeout);
    } on TimeoutException {
      throw WhoopApiException(WhoopCopy.errNetworkTimeout);
    }
  }

  static bool _isInvalidGrant(http.Response res) {
    if (res.statusCode != 400 && res.statusCode != 401) return false;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map) {
        final err = decoded['error']?.toString().toLowerCase();
        if (err == 'invalid_grant' || err == 'invalid_token') return true;
      }
    } catch (_) {}
    return res.statusCode == 401;
  }

  Future<void> _markAuthFailed(int expectedAuthGen) async {
    if (expectedAuthGen != _authGen) return;
    _authFailed = true;
    notifyListeners();
    final client = _client;
    if (client != null) {
      try {
        await _persistCredsIfCurrent(
          expectedAuthGen: expectedAuthGen,
          client: client,
          tokens: _tokens,
          cursorEndUtc: _cursorEndUtc,
          oldestStartUtc: _oldestStartUtc,
          lastSync: _lastSync,
          authFailed: true,
        );
      } catch (_) {}
    }
  }

  /// Single-flight rotating refresh: persists the new token pair to secure
  /// storage BEFORE returning the new access token for any API call.
  Future<String> _ensureValidAccessToken({
    required int authGen,
    required int connGen,
    String? forceRefreshIfMatches,
  }) async {
    if (authGen != _authGen || connGen != _connGen) {
      throw WhoopApiException(WhoopCopy.errDisconnectedMidSync);
    }
    final current = _tokens;
    if (current == null || _client == null) {
      throw WhoopApiException(WhoopCopy.errNotConnected);
    }
    if (_authFailed) {
      throw WhoopApiException(WhoopCopy.errAuthExpired);
    }

    final needsRefresh = forceRefreshIfMatches != null
        ? current.accessToken == forceRefreshIfMatches
        : !_now().toUtc().isBefore(current.expiresAtUtc.subtract(_refreshSkew));

    if (!needsRefresh) return current.accessToken;

    final inflight = _refreshInFlight;
    if (inflight != null) {
      final token = await inflight;
      if (connGen != _connGen) {
        throw WhoopApiException(WhoopCopy.errDisconnectedMidSync);
      }
      return token;
    }

    final run = _performRefresh(expectedAuthGen: authGen, expectedConnGen: connGen);
    _refreshInFlight = run;
    try {
      return await run;
    } finally {
      if (identical(_refreshInFlight, run)) _refreshInFlight = null;
    }
  }

  Future<String> _performRefresh({
    required int expectedAuthGen,
    required int expectedConnGen,
  }) async {
    final client = _client;
    final current = _tokens;
    final refreshToken = current?.refreshToken;
    if (client == null || current == null) {
      throw WhoopApiException(WhoopCopy.errNotConnected);
    }
    if (refreshToken == null || refreshToken.isEmpty) {
      await _markAuthFailed(expectedAuthGen);
      throw WhoopApiException(WhoopCopy.errAuthExpired);
    }

    final res = await _sendHttp(
      () => _http.post(
        Uri.parse('$_authBase/token'),
        body: {
          'grant_type': 'refresh_token',
          'refresh_token': refreshToken,
          'client_id': client.id,
          'client_secret': client.secret,
          'scope': 'offline',
        },
      ),
    );

    if (expectedAuthGen != _authGen || expectedConnGen != _connGen) {
      throw WhoopApiException(WhoopCopy.errDisconnectedMidSync);
    }

    if (_isInvalidGrant(res)) {
      await _markAuthFailed(expectedAuthGen);
      throw WhoopApiException(WhoopCopy.errAuthExpired);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw WhoopApiException(WhoopCopy.httpError(res.statusCode));
    }

    final rotated = _parseTokenResponse(
      res.body,
      fallbackRefreshToken: refreshToken,
    );

    // CRITICAL: persist the rotated refresh token BEFORE updating in-memory
    // state or using the new access token.
    await _persistCredsIfCurrent(
      expectedAuthGen: expectedAuthGen,
      client: client,
      tokens: rotated,
      cursorEndUtc: _cursorEndUtc,
      oldestStartUtc: _oldestStartUtc,
      lastSync: _lastSync,
      authFailed: false,
    );

    if (expectedAuthGen != _authGen || expectedConnGen != _connGen) {
      throw WhoopApiException(WhoopCopy.errDisconnectedMidSync);
    }

    _tokens = rotated;
    _authFailed = false;
    notifyListeners();
    return rotated.accessToken;
  }

  /// Fetches a single authenticated WHOOP API v2 GET request with single-retry
  /// 401 refresh and bounded 429 rate-limit waits using `X-RateLimit-Reset`.
  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    required int authGen,
    required int connGen,
    required RymeWriteGuard guard,
  }) async {
    var refreshedOnce = false;
    var rateRetries = 0;

    while (true) {
      _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);
      final token = await _ensureValidAccessToken(
        authGen: authGen,
        connGen: connGen,
      );
      _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);

      final res = await _sendHttp(
        () => _http.get(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        ),
      );

      _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);

      if (res.statusCode == 401) {
        if (refreshedOnce) {
          await _markAuthFailed(authGen);
          throw WhoopApiException(WhoopCopy.errAuthExpired);
        }
        refreshedOnce = true;
        await _ensureValidAccessToken(
          authGen: authGen,
          connGen: connGen,
          forceRefreshIfMatches: token,
        );
        continue;
      }

      if (res.statusCode == 429) {
        if (rateRetries >= _maxRateLimitRetries) {
          throw WhoopApiException(WhoopCopy.errRateLimited);
        }
        rateRetries++;
        final wait = _rateLimitWait(res.headers);
        await _delay(wait);
        continue;
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw WhoopApiException(WhoopCopy.httpError(res.statusCode));
      }

      final Object? decoded;
      try {
        decoded = jsonDecode(res.body);
      } catch (_) {
        throw WhoopApiException(WhoopCopy.httpError(res.statusCode));
      }
      if (decoded is! Map) {
        throw WhoopApiException(WhoopCopy.httpError(res.statusCode));
      }
      return Map<String, dynamic>.from(decoded);
    }
  }

  static Duration _rateLimitWait(Map<String, String> headers) {
    String? raw;
    for (final e in headers.entries) {
      if (e.key.toLowerCase() == 'x-ratelimit-reset') {
        raw = e.value;
        break;
      }
    }
    if (raw == null) {
      for (final e in headers.entries) {
        if (e.key.toLowerCase() == 'retry-after') {
          raw = e.value;
          break;
        }
      }
    }
    final parsed = raw == null ? null : double.tryParse(raw.trim());
    var sec = (parsed != null && parsed.isFinite && parsed > 0)
        ? parsed.ceil()
        : _defaultRateLimitWaitSec;
    if (sec > _maxRateLimitWaitSec) sec = _maxRateLimitWaitSec;
    return Duration(seconds: sec);
  }

  Future<List<Map<String, dynamic>>> _fetchPagedCollection(
    String path, {
    required DateTime startUtc,
    required DateTime endUtc,
    required int authGen,
    required int connGen,
    required RymeWriteGuard guard,
    required bool Function() consumeRequestSlot,
  }) async {
    final records = <Map<String, dynamic>>[];
    final seenTokens = <String>{};
    String? nextToken;

    for (var page = 0; page < _maxPagesPerCollection; page++) {
      if (!consumeRequestSlot()) {
        await _delay(_pagePacing);
      }
      final uri = Uri.parse('$_apiBase/$path').replace(
        queryParameters: {
          'limit': '$_pageLimit',
          'start': startUtc.toUtc().toIso8601String(),
          'end': endUtc.toUtc().toIso8601String(),
          'nextToken': ?nextToken,
        },
      );
      final body = await _getJson(
        uri,
        authGen: authGen,
        connGen: connGen,
        guard: guard,
      );
      final rawList = body['records'];
      if (rawList is! List) {
        throw WhoopApiException(WhoopCopy.errIncompletePage);
      }
      for (final item in rawList) {
        final uid = item is Map ? item['user_id'] : null;
        if (item is! Map ||
            !(uid is int || (uid is String && uid.trim().isNotEmpty))) {
          throw WhoopApiException(WhoopCopy.errIncompletePage);
        }
        records.add(Map<String, dynamic>.from(item));
      }
      final rawNext = body['next_token'];
      if (rawNext == null || rawNext == '') return records;
      if (rawNext is! String) {
        throw WhoopApiException(WhoopCopy.errIncompletePage);
      }
      if (!seenTokens.add(rawNext)) {
        throw WhoopApiException(WhoopCopy.errRepeatingPagination);
      }
      nextToken = rawNext;
    }
    // Never move a cursor past pages that were not downloaded.
    throw WhoopApiException(WhoopCopy.errIncompletePage);
  }

  void _assertSyncStillValid({
    required int authGen,
    required int connGen,
    required RymeWriteGuard guard,
  }) {
    if (ResetGate.changedSince(guard.generation)) {
      throw WhoopApiException(WhoopCopy.errResetMidSync);
    }
    if (connGen != _connGen || authGen != _authGen || _tokens == null) {
      throw WhoopApiException(WhoopCopy.errDisconnectedMidSync);
    }
  }

  /// Single-flight sync of WHOOP API v2 cycles, recoveries, sleep, and
  /// workouts into the local database through [AppState.runWhoopImport] and
  /// [WhoopImporter.importRecords].
  ///
  /// When [older] is true, pages backward 180 days from the oldest synced start
  /// without advancing the forward cursor.
  Future<WhoopImportResult> sync(AppState app, {bool older = false}) {
    final inflight = _syncInFlight;
    if (inflight != null) return inflight;

    _syncing = true;
    notifyListeners();

    late final Future<WhoopImportResult> wrapped;
    wrapped = _runSync(app, older: older).whenComplete(() {
      if (identical(_syncInFlight, wrapped)) {
        _syncInFlight = null;
        _syncing = false;
        notifyListeners();
      }
    });
    _syncInFlight = wrapped;
    return wrapped;
  }

  // Keep the worker closure separate from AppState and the HTTP client.
  static Future<WhoopApiMappedBatch> _mapBatch(
    List<Map<String, dynamic>> cycles,
    List<Map<String, dynamic>> recoveries,
    List<Map<String, dynamic>> sleeps,
    List<Map<String, dynamic>> workouts,
    DateTime startUtc,
    DateTime endUtc,
  ) => Isolate.run(() => WhoopImporter.mapApiRecords(
    cycles: cycles,
    recoveries: recoveries,
    sleeps: sleeps,
    workouts: workouts,
    fromUtc: startUtc,
    beforeUtc: endUtc,
  ));

  Future<WhoopImportResult> _runSync(
    AppState app, {
    required bool older,
  }) async {
    if (!_loaded) await load();
    if (!connected) throw WhoopApiException(WhoopCopy.errNotConnected);
    if (_authFailed) throw WhoopApiException(WhoopCopy.errAuthExpired);

    final authGen = _authGen;
    final connGen = _connGen;
    final resetGen = ResetGate.generation;
    if (ResetGate.active) throw WhoopApiException(WhoopCopy.errResetMidSync);
    final storeId = await LocalDb.storeIdentity();
    final guard = (generation: resetGen, identity: storeId);
    final upperBound = _now().toUtc();

    final DateTime startUtc;
    final DateTime endUtc;
    if (older) {
      endUtc = _oldestStartUtc ?? _cursorEndUtc ?? upperBound;
      startUtc = endUtc.subtract(_firstSyncWindow);
    } else if (_cursorEndUtc == null) {
      endUtc = upperBound;
      startUtc = upperBound.subtract(_firstSyncWindow);
    } else {
      endUtc = upperBound;
      startUtc = _cursorEndUtc!.subtract(_cursorOverlap);
    }

    var isFirstRequest = true;
    bool consumeFirst() {
      if (!isFirstRequest) return false;
      isFirstRequest = false;
      return true;
    }

    // All HTTP and JSON mapping stay outside the storage lock.
    final cycles = await _fetchPagedCollection(
      'cycle',
      startUtc: startUtc,
      endUtc: endUtc,
      authGen: authGen,
      connGen: connGen,
      guard: guard,
      consumeRequestSlot: consumeFirst,
    );
    final recoveries = await _fetchPagedCollection(
      'recovery',
      startUtc: startUtc,
      endUtc: endUtc,
      authGen: authGen,
      connGen: connGen,
      guard: guard,
      consumeRequestSlot: consumeFirst,
    );
    final sleeps = await _fetchPagedCollection(
      'activity/sleep',
      startUtc: startUtc,
      endUtc: endUtc,
      authGen: authGen,
      connGen: connGen,
      guard: guard,
      consumeRequestSlot: consumeFirst,
    );
    final workouts = await _fetchPagedCollection(
      'activity/workout',
      startUtc: startUtc,
      endUtc: endUtc,
      authGen: authGen,
      connGen: connGen,
      guard: guard,
      consumeRequestSlot: consumeFirst,
    );

    _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);

    final mapped = await _mapBatch(
      cycles, recoveries, sleeps, workouts, startUtc, endUtc,
    );
    _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);

    if (mapped.multipleAccounts) {
      throw WhoopApiException(WhoopCopy.errMultipleAccounts);
    }

    // Partial imports commit row by row. Bind before the first possible
    // write, even when the last import never got as far as its cursor.
    if (mapped.userId != null &&
        (mapped.days.isNotEmpty || mapped.workouts.isNotEmpty)) {
      await _bindHistoryUser(mapped.userId!, connGen);
      _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);
    }

    final result = await app.runWhoopImport(
      (engine, profile) => WhoopImporter.importRecords(
        days: mapped.days,
        workouts: mapped.workouts,
        channel: 'api',
        guard: guard,
        stillConnected: () =>
            connGen == _connGen && authGen == _authGen && _tokens != null,
        engine: engine,
        profile: profile,
      ),
    );

    // Recheck gates after storage writes; discard late completion if reset or
    // disconnected.
    _assertSyncStillValid(authGen: authGen, connGen: connGen, guard: guard);
    if (await LocalDb.storeIdentity() != storeId) {
      throw WhoopApiException(WhoopCopy.errStoreChangedMidSync);
    }

    // Commit the cursor only after all pages, writes and rollup succeed.
    if (result.finalizeError == null) {
      final syncedAt = _now();
      DateTime? nextCursor = _cursorEndUtc;
      DateTime? nextOldest = _oldestStartUtc;

      if (older) {
        nextOldest = startUtc;
      } else {
        var candidateCursor = endUtc;
        // Keep recent PENDING_SCORE boundary records inside the next 72h
        // overlap window (bounded to at most 7 days back so an abandoned
        // historical record cannot pin the cursor forever).
        final pending = mapped.earliestPendingUtc;
        if (pending != null) {
          final floor = endUtc.subtract(_pendingHoldCap);
          if (!pending.isBefore(floor)) {
            final holdCursor = pending.add(_cursorOverlap);
            if (holdCursor.isBefore(candidateCursor)) {
              candidateCursor = holdCursor;
            }
          }
        }
        if (nextCursor == null || candidateCursor.isAfter(nextCursor)) {
          nextCursor = candidateCursor;
        }
        nextOldest ??= startUtc;
      }

      final client = _client;
      if (client != null && connGen == _connGen && authGen == _authGen) {
        await _persistCredsIfCurrent(
          expectedAuthGen: authGen,
          client: client,
          tokens: _tokens,
          cursorEndUtc: nextCursor,
          oldestStartUtc: nextOldest,
          lastSync: syncedAt,
          authFailed: false,
        );
        _cursorEndUtc = nextCursor;
        _oldestStartUtc = nextOldest;
        _lastSync = syncedAt;
        notifyListeners();
      }
    }

    return result;
  }

  // Day deletion and merge restore rotate storeIdentity but keep history.
  // Only a full reset releases this binding. Read it under the same queue as
  // disconnect/reset, including when setup skipped load() or it failed.
  Future<void> _bindHistoryUser(String userId, int expectedConnGen) =>
      _serialStore(() async {
        if (expectedConnGen != _connGen) return;
        final raw = await _secure.read(
          key: _kHistoryUser,
          iOptions: _apple,
          mOptions: _macos,
        );
        if (expectedConnGen != _connGen) return;
        if (raw != null) {
          final decoded = jsonDecode(raw);
          if (decoded is! Map || decoded['user_id']?.toString() != userId) {
            throw WhoopApiException(WhoopCopy.errAccountMismatch);
          }
          return;
        }
        await _secure.write(
          key: _kHistoryUser,
          value: jsonEncode({'user_id': userId}),
          iOptions: _apple,
          mOptions: _macos,
        );
      });

  /// Foreground auto-sync: runs at most once every 6 hours (including after
  /// failed attempts) and never throws into lifecycle callers.
  Future<void> maybeAutoSync(AppState app) async {
    try {
      if (!_loaded) await load();
      if (!connected || _authFailed || _syncing) return;
      final currentNow = _now();
      if (_lastAutoAttempt != null &&
          currentNow.difference(_lastAutoAttempt!) < _autoSyncCooldown) {
        return;
      }
      if (_lastSync != null &&
          currentNow.difference(_lastSync!) < _autoSyncCooldown) {
        return;
      }
      _lastAutoAttempt = currentNow;
      await sync(app);
    } catch (_) {
      // Throttled by _lastAutoAttempt; never loud on foreground resume.
    }
  }

  /// Attempts to revoke WHOOP access (`DELETE /v2/user/access`), always clears
  /// local credentials, cursor, and live state (keeping the historical account
  /// binding separate so reconnecting a different account cannot mix data),
  /// and throws [WhoopApiException] if remote revocation or local deletion
  /// failed.
  Future<void> disconnect() async {
    final tokenForRevoke = _tokens?.accessToken;
    cancelSignIn();
    _authGen++;
    _connGen++;

    // Stop foreground sync immediately. Revocation can take a full timeout,
    // and must never clear a new connection established while offline.
    _tokens = null;
    Object? deleteError;
    try {
      await _serialStore(() async {
        await _secure.delete(
          key: _kCreds,
          iOptions: _apple,
          mOptions: _macos,
        );
      });
    } catch (e) {
      deleteError = e;
    } finally {
      _authGen++;
      _connGen++;
      _client = null;
      _tokens = null;
      _cursorEndUtc = null;
      _oldestStartUtc = null;
      _lastSync = null;
      _lastAutoAttempt = null;
      _authFailed = false;
      _refreshInFlight = null;
      _syncInFlight = null;
      _syncing = false;
      notifyListeners();
    }

    Object? revokeError;
    if (tokenForRevoke != null && tokenForRevoke.isNotEmpty) {
      try {
        final res = await _sendHttp(
          () => _http.delete(
            Uri.parse('$_apiBase/user/access'),
            headers: {'Authorization': 'Bearer $tokenForRevoke'},
          ),
        );
        if (res.statusCode < 200 || res.statusCode >= 300) {
          revokeError = res.statusCode;
        }
      } catch (e) {
        revokeError = e;
      }
    }

    if (deleteError != null) {
      throw WhoopApiException(WhoopCopy.errLocalClearFailed);
    }
    if (revokeError != null) {
      throw WhoopApiException(WhoopCopy.errRevokeFailed);
    }
  }

  /// Local-only reset for `AppState._resetAllDataLocked`. Cancels sign-in,
  /// invalidates in-flight syncs/refreshes, clears BOTH credentials and the
  /// historical account binding without network I/O or waiting on
  /// `withStorageOperation`, and propagates any Keychain deletion failure.
  Future<void> resetForWipe() async {
    cancelSignIn();
    _authGen++;
    _connGen++;

    Object? firstError;
    try {
      await _serialStore(() async {
        try {
          await _secure.delete(
            key: _kCreds,
            iOptions: _apple,
            mOptions: _macos,
          );
        } catch (e) {
          firstError ??= e;
        }
        try {
          await _secure.delete(
            key: _kHistoryUser,
            iOptions: _apple,
            mOptions: _macos,
          );
        } catch (e) {
          firstError ??= e;
        }
      });
    } finally {
      _authGen++;
      _connGen++;
      _client = null;
      _tokens = null;
      _cursorEndUtc = null;
      _oldestStartUtc = null;
      _lastSync = null;
      _lastAutoAttempt = null;
      _authFailed = false;
      _refreshInFlight = null;
      _syncInFlight = null;
      _syncing = false;
      _loaded = false;
      notifyListeners();
    }

    if (firstError != null) {
      throw firstError!;
    }
  }
}
