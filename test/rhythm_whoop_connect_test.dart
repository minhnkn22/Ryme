// Widget tests for the WHOOP connection screen and status panel (Slice U1).
//
// Zero real network or credentials: the WhoopApi gets an http MockClient, an
// in-memory secure-storage platform, a fake sign-in listener and an injected
// URL opener. All identifiers and tokens below are synthetic placeholders.
// Layout checks run at 320 / 390 / 402 (402×874 capture geometry) / 430
// logical px at normal and large text scale and fail on any overflow.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openstrap_edge/import/whoop_import.dart';
import 'package:openstrap_edge/integrations/oauth_loopback.dart';
import 'package:openstrap_edge/integrations/whoop_api.dart';
import 'package:openstrap_edge/rhythm/seed_copy.dart';
import 'package:openstrap_edge/rhythm/whoop_connect.dart';
import 'package:openstrap_edge/rhythm/whoop_copy.dart';

const _surfaces = <Size>[
  Size(320, 568),
  Size(390, 844),
  Size(402, 874),
  Size(430, 932),
];
const _scales = <double>[1.0, 2.0];

// Synthetic placeholders — not real WHOOP credentials.
const _fakeId = 'fixture-client-id';
const _fakeSecret = 'fixture-client-secret';
const _credsKey = 'whoop_api_creds';
const _callback = 'http://localhost:8719/whoop/callback';

final _now = DateTime(2027, 1, 1, 12);

class _MemorySecure extends FlutterSecureStoragePlatform {
  final Map<String, String> store = {};

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => store.containsKey(key);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async => store.remove(key);

  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      store.clear();

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => store[key];

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(store);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async => store[key] = value;
}

/// Sign-in listener stand-in: opens the authorize page through the injected
/// opener, then waits on [gate] instead of binding a socket.
class _FakeAuth extends LoopbackAuth {
  final gate = Completer<LoopbackResult>();
  _FakeAuth()
    : super(
        host: 'localhost',
        path: '/whoop/callback',
        port: 8719,
        stateLength: 8,
      );

  @override
  Future<LoopbackResult> run({
    required Uri Function(String redirectUri, String state, String challenge)
    authorize,
    required Future<bool> Function(Uri) open,
    Duration timeout = const Duration(minutes: 10),
  }) async {
    if (!await open(authorize(_callback, 'st8chars', 'unused'))) {
      throw OAuthException('Could not open the browser.');
    }
    return gate.future;
  }

  @override
  void cancel() {
    if (!gate.isCompleted) {
      gate.completeError(OAuthException('Sign-in was cancelled.'));
    }
  }

  void approve() => gate.complete(
    const LoopbackResult(
      {'code': 'fixture-code', 'state': 'st8chars'},
      _callback,
      '',
    ),
  );
}

class _Harness {
  final secure = _MemorySecure();
  final requests = <http.Request>[];
  final opened = <Uri>[];
  _FakeAuth? auth;
  late final WhoopApi api;

  _Harness() {
    FlutterSecureStoragePlatform.instance = secure;
    api = WhoopApi(
      client: MockClient((req) async {
        requests.add(req);
        if (req.url.path.endsWith('/oauth2/token')) {
          return http.Response(
            jsonEncode({
              'access_token': 'fixture-access',
              'refresh_token': 'fixture-refresh',
              'expires_in': 3600,
            }),
            200,
          );
        }
        if (req.method == 'DELETE') return http.Response('', 204);
        return http.Response('{}', 404);
      }),
      now: () => _now,
      delay: (_) async {},
      authFactory: (_) => auth = _FakeAuth(),
    );
  }

  /// Seeds secure storage as if a previous session had saved it.
  void saved({
    bool tokens = false,
    bool authFailed = false,
    DateTime? lastSync,
    String redirect = _callback,
  }) {
    secure.store[_credsKey] = jsonEncode({
      'client_id': _fakeId,
      'client_secret': _fakeSecret,
      'redirect_uri': redirect,
      if (tokens) 'access_token': 'fixture-access',
      if (tokens) 'refresh_token': 'fixture-refresh',
      if (tokens)
        'expires_at_ms': _now
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
      if (lastSync != null) 'last_sync_ms': lastSync.millisecondsSinceEpoch,
      'auth_failed': authFailed,
    });
  }

  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}

Future<void> _surface(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Widget _app(Widget home, {double scale = 1.0}) => MaterialApp(
  theme: ThemeData.dark(),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: home,
);

typedef _SyncCall = ({bool older, void Function(int days)? onProgress});

WhoopSyncRunner _runner(
  List<_SyncCall> calls, [
  Future<WhoopImportResult> Function(_SyncCall call)? respond,
]) => ({required bool older, void Function(int days)? onProgress}) {
  final call = (older: older, onProgress: onProgress);
  calls.add(call);
  return respond?.call(call) ?? Future.value(WhoopImportResult(3, 1));
};

Future<void> _pumpScreen(
  WidgetTester tester,
  _Harness h, {
  WhoopSyncRunner? onSync,
  Future<void> Function()? onImportZip,
  Future<bool> Function(bool)? onSeedToggle,
  bool seedEnabled = true,
  double scale = 1.0,
}) async {
  await tester.pumpWidget(
    _app(
      WhoopConnectScreen(
        api: h.api,
        openUrl: h.open,
        onSync: onSync ?? _runner([]),
        onImportZip: onImportZip,
        seedEnabled: seedEnabled,
        onSeedToggle: onSeedToggle ?? (_) async => true,
        now: () => _now,
      ),
      scale: scale,
    ),
  );
  await tester.pump();
  await tester.pump();
}

Finder _button(String label) => find.widgetWithText(FilledButton, label);

String _shownCallback(WidgetTester tester) => tester
    .widget<SelectableText>(find.byKey(const ValueKey('whoop-callback-url')))
    .data!;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  // A focused field scrolls itself back on screen; drop focus first so the
  // scroll position set by ensureVisible holds for the tap.
  FocusManager.instance.primaryFocus?.unfocus();
  // Field helper/error swaps animate their height; let layout settle so the
  // target does not move between ensureVisible and the tap.
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump();
}

void main() {
  late FlutterSecureStoragePlatform previous;
  setUp(() => previous = FlutterSecureStoragePlatform.instance);
  tearDown(() => FlutterSecureStoragePlatform.instance = previous);

  testWidgets('unconfigured: setup steps, exact callback, scopes, dashboard', (
    tester,
  ) async {
    final h = _Harness();
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _surface(tester, const Size(402, 874));
    await _pumpScreen(tester, h);

    expect(find.text(WhoopCopy.screenTitle.toUpperCase()), findsOneWidget);
    expect(
      find.text(WhoopCopy.statusNotConfigured.toUpperCase()),
      findsOneWidget,
    );
    expect(find.text(WhoopCopy.setupHeading.toUpperCase()), findsOneWidget);
    for (final s in [
      WhoopCopy.setupStep1Title,
      WhoopCopy.setupStep2Title,
      WhoopCopy.setupStep3Title,
      WhoopCopy.setupStep4Title,
    ]) {
      expect(find.text(s), findsOneWidget);
    }
    expect(_shownCallback(tester), _callback);
    for (final scope in [
      'read:recovery',
      'read:cycles',
      'read:sleep',
      'read:workout',
      'offline',
    ]) {
      expect(find.text(scope), findsOneWidget);
    }
    expect(find.text(WhoopCopy.connectAction), findsNothing);
    expect(find.text(WhoopCopy.disconnectAction), findsNothing);
    expect(find.text(WhoopCopy.syncNowAction), findsNothing);

    await _tap(tester, find.text(WhoopCopy.openDeveloperDashboard));
    expect(h.opened.single, Uri.parse('https://developer-dashboard.whoop.com'));

    await _tap(tester, find.text(WhoopCopy.copyCallbackAction));
    expect(copied, _callback);
    expect(find.text(WhoopCopy.callbackCopied), findsOneWidget);
    expect(h.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('secret is obscured by default and toggles visibility', (
    tester,
  ) async {
    final h = _Harness();
    await _pumpScreen(tester, h);
    final secret = find.byKey(const ValueKey('whoop-client-secret'));
    await tester.ensureVisible(secret);
    await tester.enterText(secret, _fakeSecret);
    await tester.pump();

    TextField field() => tester.widget<TextField>(secret);
    expect(field().obscureText, isTrue);
    expect(field().enableSuggestions, isFalse);
    expect(field().autocorrect, isFalse);

    await _tap(tester, find.byTooltip(WhoopCopy.showSecretLabel));
    expect(field().obscureText, isFalse);
    expect(find.byTooltip(WhoopCopy.hideSecretLabel), findsOneWidget);

    await _tap(tester, find.byTooltip(WhoopCopy.hideSecretLabel));
    expect(field().obscureText, isTrue);
  });

  testWidgets('missing fields and a remote callback are refused before save', (
    tester,
  ) async {
    final h = _Harness();
    await _pumpScreen(tester, h);

    await _tap(tester, _button(WhoopCopy.saveCredentialsAction));
    expect(find.text(WhoopCopy.errMissingClient), findsOneWidget);
    expect(h.secure.store, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('whoop-client-id')),
      _fakeId,
    );
    await tester.enterText(
      find.byKey(const ValueKey('whoop-client-secret')),
      _fakeSecret,
    );
    await _tap(tester, find.byKey(const ValueKey('whoop-custom-switch')));
    final custom = find.byKey(const ValueKey('whoop-custom-callback'));
    expect(custom, findsOneWidget);
    expect(find.text(WhoopCopy.customCallbackHelp), findsOneWidget);

    await tester.enterText(custom, 'https://example.com/whoop/callback');
    await _tap(tester, _button(WhoopCopy.saveCredentialsAction));
    expect(find.text(WhoopCopy.errInvalidRedirectUri), findsOneWidget);
    expect(h.secure.store, isEmpty);
    expect(h.api.configured, isFalse);

    // A valid loopback override is accepted and shown as the callback.
    await tester.enterText(custom, 'http://127.0.0.1:9911/cb');
    await tester.pump();
    expect(_shownCallback(tester), 'http://127.0.0.1:9911/cb');
    await _tap(tester, _button(WhoopCopy.saveCredentialsAction));
    expect(h.api.configured, isTrue);
    expect(h.api.redirectUri, Uri.parse('http://127.0.0.1:9911/cb'));

    // "Use default URL" resets the override in the edit form.
    await _tap(tester, find.text(WhoopCopy.editCredentialsAction));
    await _tap(tester, find.text(WhoopCopy.resetCallbackAction));
    expect(find.byKey(const ValueKey('whoop-custom-callback')), findsNothing);
    expect(_shownCallback(tester), _callback);
    expect(tester.takeException(), isNull);
  });

  testWidgets('save → ready, connect → waiting, cancel sign-in', (
    tester,
  ) async {
    final h = _Harness();
    final syncs = <_SyncCall>[];
    await _pumpScreen(tester, h, onSync: _runner(syncs));

    await tester.enterText(
      find.byKey(const ValueKey('whoop-client-id')),
      _fakeId,
    );
    await tester.enterText(
      find.byKey(const ValueKey('whoop-client-secret')),
      _fakeSecret,
    );
    await _tap(tester, _button(WhoopCopy.saveCredentialsAction));

    expect(find.text(WhoopCopy.credentialsSaved), findsOneWidget);
    expect(find.text(WhoopCopy.statusConfigured.toUpperCase()), findsOneWidget);
    expect(find.byKey(const ValueKey('whoop-client-secret')), findsNothing);
    expect(find.text(_fakeId), findsOneWidget);
    expect(_shownCallback(tester), _callback);

    await _tap(tester, _button(WhoopCopy.connectAction));
    expect(find.text(WhoopCopy.waitingForBrowser), findsOneWidget);
    expect(find.text(WhoopCopy.cancelSignInAction), findsOneWidget);
    final authorize = h.opened.single;
    expect(authorize.host, 'api.prod.whoop.com');
    expect(authorize.queryParameters['scope'], WhoopApi.scopes);
    expect(authorize.queryParameters['redirect_uri'], _callback);
    expect(authorize.toString(), isNot(contains(_fakeSecret)));
    // Everything else is locked while the browser is open.
    expect(
      tester
          .widget<FilledButton>(_button(WhoopCopy.disconnectAction))
          .onPressed,
      isNull,
    );

    await _tap(tester, find.text(WhoopCopy.cancelSignInAction));
    expect(find.text(WhoopCopy.waitingForBrowser), findsNothing);
    expect(find.text(WhoopCopy.errSignInCancelled), findsOneWidget);
    expect(h.api.connected, isFalse);
    expect(syncs, isEmpty);
    expect(h.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('approved sign-in connects and runs the first sync', (
    tester,
  ) async {
    final h = _Harness()..saved();
    final syncs = <_SyncCall>[];
    await _pumpScreen(tester, h, onSync: _runner(syncs));
    expect(find.text(WhoopCopy.statusConfigured.toUpperCase()), findsOneWidget);

    await _tap(tester, _button(WhoopCopy.connectAction));
    h.auth!.approve();
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(h.api.connected, isTrue);
    final exchange = h.requests.single;
    expect(exchange.url.path, endsWith('/oauth2/token'));
    expect(exchange.url.query, isEmpty);
    expect(exchange.bodyFields['code'], 'fixture-code');
    expect(syncs.single.older, isFalse);
    expect(find.text(WhoopCopy.statusConnected.toUpperCase()), findsOneWidget);
    expect(
      find.text(WhoopCopy.syncResultText(days: 3, workouts: 1)),
      findsOneWidget,
    );
    expect(find.text(WhoopCopy.syncNowAction), findsOneWidget);
    expect(find.text(WhoopCopy.connectedSummary), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('connected: last sync, live progress, then the result', (
    tester,
  ) async {
    final h = _Harness()
      ..saved(tokens: true, lastSync: _now.subtract(const Duration(hours: 2)));
    final gate = Completer<WhoopImportResult>();
    final syncs = <_SyncCall>[];
    await _pumpScreen(tester, h, onSync: _runner(syncs, (_) => gate.future));
    expect(find.text(WhoopCopy.statusConnected.toUpperCase()), findsOneWidget);
    expect(find.text('Last synced 2h ago'), findsOneWidget);
    expect(find.text(WhoopCopy.importZipFallbackAction), findsNothing);

    await _tap(tester, _button(WhoopCopy.syncNowAction));
    expect(syncs.single.older, isFalse);
    expect(find.text(WhoopCopy.statusSyncing.toUpperCase()), findsOneWidget);
    expect(find.text(WhoopCopy.statusSyncing), findsOneWidget);
    expect(
      tester.widget<FilledButton>(_button(WhoopCopy.syncNowAction)).onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(_button(WhoopCopy.importOlderAction))
          .onPressed,
      isNull,
    );

    syncs.single.onProgress!(5);
    await tester.pump();
    expect(find.text(WhoopCopy.syncProgressText(5)), findsOneWidget);

    gate.complete(WhoopImportResult(12, 2, 1));
    await tester.pump();
    expect(
      find.text(
        WhoopCopy.syncResultText(days: 12, workouts: 2, skippedExistingDays: 1),
      ),
      findsOneWidget,
    );
    expect(find.text(WhoopCopy.statusConnected.toUpperCase()), findsOneWidget);
    expect(
      tester.widget<FilledButton>(_button(WhoopCopy.syncNowAction)).onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('unexpected sync errors do not echo exception details', (t) async {
    final h = _Harness()..saved(tokens: true, lastSync: _now);
    await _pumpScreen(t, h, onSync: _runner([], (_) async {
      throw StateError('private details');
    }));
    await _tap(t, _button(WhoopCopy.syncNowAction));
    expect(find.text(WhoopCopy.errSyncFailed), findsOneWidget);
    expect(find.textContaining('private details'), findsNothing);
  });

  testWidgets('older history import pages back and surfaces its errors', (
    tester,
  ) async {
    final h = _Harness()..saved(tokens: true, lastSync: _now);
    final syncs = <_SyncCall>[];
    var n = 0;
    await _pumpScreen(
      tester,
      h,
      onSync: _runner(syncs, (call) async {
        n++;
        if (n == 1) throw WhoopApiException(WhoopCopy.errNoOlderCursor);
        return WhoopImportResult(40, 0);
      }),
    );
    expect(find.text('Last synced just now'), findsOneWidget);

    await _tap(tester, _button(WhoopCopy.importOlderAction));
    expect(syncs.last.older, isTrue);
    expect(find.text(WhoopCopy.errNoOlderCursor), findsOneWidget);

    await _tap(tester, _button(WhoopCopy.importOlderAction));
    expect(syncs.length, 2);
    expect(syncs.last.older, isTrue);
    expect(
      find.text(WhoopCopy.syncResultText(days: 40, workouts: 0)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('authFailed shows the reconnect banner and pauses sync', (
    tester,
  ) async {
    final h = _Harness()..saved(tokens: true, authFailed: true, lastSync: _now);
    await _pumpScreen(tester, h);

    expect(
      find.text(WhoopCopy.statusReconnectNeeded.toUpperCase()),
      findsOneWidget,
    );
    expect(find.text(WhoopCopy.reconnectBannerTitle), findsOneWidget);
    expect(find.text(WhoopCopy.reconnectBannerBody), findsOneWidget);
    expect(_button(WhoopCopy.reconnectAction), findsOneWidget);
    expect(find.text(WhoopCopy.syncNowAction), findsNothing);
    expect(find.text(WhoopCopy.importOlderAction), findsNothing);
    expect(find.text(WhoopCopy.editCredentialsAction), findsOneWidget);

    await _tap(tester, _button(WhoopCopy.reconnectAction));
    expect(find.text(WhoopCopy.waitingForBrowser), findsOneWidget);
    h.auth!.approve();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(h.api.authFailed, isFalse);
    expect(find.text(WhoopCopy.reconnectBannerTitle), findsNothing);
    expect(find.text(WhoopCopy.syncNowAction), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disconnect needs confirmation and clears saved credentials', (
    tester,
  ) async {
    final h = _Harness()..saved(tokens: true, lastSync: _now);
    await _pumpScreen(tester, h);

    await _tap(tester, _button(WhoopCopy.disconnectAction));
    await tester.pumpAndSettle();
    expect(find.text(WhoopCopy.disconnectDialogTitle), findsOneWidget);
    expect(find.text(WhoopCopy.disconnectDialogBody), findsOneWidget);

    await tester.tap(find.text(WhoopCopy.disconnectCancelAction));
    await tester.pumpAndSettle();
    expect(h.api.connected, isTrue);
    expect(h.requests, isEmpty);
    expect(h.secure.store.containsKey(_credsKey), isTrue);

    await _tap(tester, _button(WhoopCopy.disconnectAction));
    await tester.pumpAndSettle();
    await tester.tap(find.text(WhoopCopy.disconnectConfirmAction));
    await tester.pumpAndSettle();

    expect(h.requests.single.method, 'DELETE');
    expect(h.api.configured, isFalse);
    expect(h.secure.store.containsKey(_credsKey), isFalse);
    expect(find.text(WhoopCopy.disconnectedMessage), findsOneWidget);
    expect(
      find.text(WhoopCopy.statusNotConfigured.toUpperCase()),
      findsOneWidget,
    );
    expect(find.text(WhoopCopy.setupHeading.toUpperCase()), findsOneWidget);
    expect(find.text(_fakeId), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seed switch saves through the injected writer', (tester) async {
    final h = _Harness();
    final writes = <bool>[];
    var ok = false;
    await _pumpScreen(
      tester,
      h,
      onSeedToggle: (v) async {
        writes.add(v);
        return ok;
      },
    );
    final sw = find.byKey(const ValueKey('whoop-seed-switch'));
    expect(find.text(WhoopCopy.seedToggleTitle), findsOneWidget);
    expect(find.text(WhoopCopy.seedToggleSubtitle), findsOneWidget);
    expect(tester.widget<Switch>(sw).value, isTrue);

    await _tap(tester, sw);
    expect(writes, [false]);
    expect(tester.widget<Switch>(sw).value, isTrue);
    expect(find.text(kSeedToggleSaveFailed), findsOneWidget);

    ok = true;
    await _tap(tester, sw);
    expect(writes, [false, false]);
    expect(tester.widget<Switch>(sw).value, isFalse);
    expect(find.text(kSeedToggleSaveFailed), findsNothing);
  });

  testWidgets('ZIP fallback is offered before connecting', (tester) async {
    final h = _Harness();
    var imports = 0;
    await _pumpScreen(tester, h, onImportZip: () async => imports++);
    expect(find.text(WhoopCopy.importZipFallbackNote), findsOneWidget);
    await _tap(tester, _button(WhoopCopy.importZipFallbackAction));
    expect(imports, 1);
  });

  testWidgets('async work finishing after the screen closed is ignored', (
    tester,
  ) async {
    final h = _Harness()..saved(tokens: true, lastSync: _now);
    final gate = Completer<WhoopImportResult>();
    await _pumpScreen(tester, h, onSync: _runner([], (_) => gate.future));
    await _tap(tester, _button(WhoopCopy.syncNowAction));
    await tester.pumpWidget(const SizedBox());
    gate.complete(WhoopImportResult(1, 0));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('WhoopConnectionPanel', () {
    testWidgets('summarises status and opens on tap', (tester) async {
      final h = _Harness()
        ..saved(
          tokens: true,
          lastSync: _now.subtract(const Duration(minutes: 5)),
        );
      await h.api.load();
      var opens = 0;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: WhoopConnectionPanel(
                api: h.api,
                onOpen: () => opens++,
                now: () => _now,
              ),
            ),
          ),
        ),
      );
      expect(find.text(WhoopCopy.screenTitle), findsOneWidget);
      expect(
        find.text(WhoopCopy.statusConnected.toUpperCase()),
        findsOneWidget,
      );
      expect(find.text('Last synced 5m ago'), findsOneWidget);
      await tester.tap(find.byType(WhoopConnectionPanel));
      expect(opens, 1);
    });
  });

  group('layout', () {
    final states = <String, void Function(_Harness h)>{
      'unconfigured': (_) {},
      'ready': (h) => h.saved(),
      'connected': (h) => h.saved(tokens: true, lastSync: _now),
      'authFailed': (h) =>
          h.saved(tokens: true, authFailed: true, lastSync: _now),
    };
    for (final size in _surfaces) {
      for (final scale in _scales) {
        final tag = '${size.width.toInt()}×${size.height.toInt()} @${scale}x';
        for (final entry in states.entries) {
          testWidgets('${entry.key} fits at $tag', (tester) async {
            final h = _Harness();
            entry.value(h);
            await _surface(tester, size);
            await _pumpScreen(
              tester,
              h,
              onImportZip: () async {},
              scale: scale,
            );
            if (entry.key == 'unconfigured') {
              // Open every optional row: custom callback, error, secret shown.
              // Row tap (not just the switch) toggles the override.
              await _tap(tester, find.text(WhoopCopy.customCallbackToggle));
              await tester.enterText(
                find.byKey(const ValueKey('whoop-custom-callback')),
                'ftp://example.com',
              );
              await _tap(tester, _button(WhoopCopy.saveCredentialsAction));
              expect(
                find.text(WhoopCopy.errInvalidRedirectUri),
                findsOneWidget,
              );
            }
            // Walk to the bottom so every row lays out on screen once.
            await tester.ensureVisible(find.text(WhoopCopy.privacyNote));
            await tester.pump();
            expect(tester.takeException(), isNull);
          });
        }

        testWidgets('waiting + disconnect dialog fit at $tag', (tester) async {
          final h = _Harness()..saved();
          await _surface(tester, size);
          await _pumpScreen(tester, h, scale: scale);
          await _tap(tester, _button(WhoopCopy.connectAction));
          expect(find.text(WhoopCopy.cancelSignInAction), findsOneWidget);
          await _tap(tester, find.text(WhoopCopy.cancelSignInAction));
          await _tap(tester, _button(WhoopCopy.disconnectAction));
          await tester.pumpAndSettle();
          expect(find.text(WhoopCopy.disconnectDialogTitle), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text(WhoopCopy.disconnectCancelAction));
          await tester.pumpAndSettle();
        });

        testWidgets('panel fits at $tag', (tester) async {
          final h = _Harness()..saved(tokens: true, authFailed: true);
          await h.api.load();
          await _surface(tester, size);
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: WhoopConnectionPanel(api: h.api, onOpen: () {}),
                ),
              ),
              scale: scale,
            ),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
