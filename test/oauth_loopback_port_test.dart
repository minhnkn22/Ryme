import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openstrap_edge/integrations/oauth_loopback.dart';
import 'package:openstrap_edge/integrations/whoop_api.dart';

Future<int> _pickFreePort() async {
  final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final port = s.port;
  await s.close(force: true);
  return port;
}

Future<int> _sendCallback(Uri uri) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(uri);
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('default LoopbackAuth stays ephemeral with 43-char state and verifier',
      () async {
    final auth = LoopbackAuth();
    String? seenRedirect;
    String? seenState;
    String? seenChallenge;

    final result = await auth.run(
      authorize: (redirect, state, challenge) {
        seenRedirect = redirect;
        seenState = state;
        seenChallenge = challenge;
        return Uri.parse('https://example.test/auth');
      },
      open: (_) async {
        final cb = Uri.parse(seenRedirect!).replace(
          queryParameters: {'code': 'abc123', 'state': seenState!},
        );
        final status = await _sendCallback(cb);
        expect(status, 200);
        return true;
      },
    );

    final parsed = Uri.parse(result.redirectUri);
    expect(parsed.host, '127.0.0.1');
    expect(parsed.path, '/callback');
    expect(parsed.port, greaterThan(0));
    expect(seenState!.length, 43);
    expect(result.verifier.length, 43);
    expect(seenChallenge, pkceChallenge(result.verifier));
    expect(result.code, 'abc123');
  });

  test('fixed port, custom path, and WHOOP 8-char state round-trip cleanly',
      () async {
    final port = await _pickFreePort();
    final auth = LoopbackAuth(
      host: 'localhost',
      path: '/whoop/callback',
      port: port,
      stateLength: WhoopApi.stateLength,
    );
    String? seenState;
    String? seenRedirect;

    final result = await auth.run(
      authorize: (redirect, state, _) {
        seenRedirect = redirect;
        seenState = state;
        return Uri.parse('https://api.prod.whoop.com/oauth/oauth2/auth');
      },
      open: (_) async {
        // State mismatch must be rejected with 400 and not complete sign-in.
        final bad = Uri.parse(seenRedirect!).replace(
          queryParameters: {'code': 'wrong', 'state': 'BADSTATE'},
        );
        expect(await _sendCallback(bad), 400);

        // Wrong path must also be rejected with 400.
        final wrongPath = Uri.parse('http://localhost:$port/other').replace(
          queryParameters: {'code': 'wrong', 'state': seenState!},
        );
        expect(await _sendCallback(wrongPath), 400);

        final good = Uri.parse(seenRedirect!).replace(
          queryParameters: {'code': 'good_code', 'state': seenState!},
        );
        expect(await _sendCallback(good), 200);
        return true;
      },
    );

    expect(seenState!.length, 8);
    expect(result.verifier.length, 43);
    expect(result.redirectUri, 'http://localhost:$port/whoop/callback');
    expect(result.code, 'good_code');

    // Listener cleanup: the fixed port must be immediately re-bindable.
    final rebind = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    await rebind.close(force: true);
  });

  test('busy IPv4 fixed port throws a worded OAuthException', () async {
    final blocker = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => blocker.close(force: true));

    final auth = LoopbackAuth(
      host: '127.0.0.1',
      path: '/whoop/callback',
      port: blocker.port,
      stateLength: 8,
    );

    await expectLater(
      auth.run(
        authorize: (_, _, _) => Uri.parse('https://example.test/auth'),
        open: (_) async => true,
      ),
      throwsA(
        isA<OAuthException>().having(
          (e) => e.message,
          'message',
          allOf(contains('${blocker.port}'), contains('already in use')),
        ),
      ),
    );
  });

  test('busy IPv6 fixed port on localhost fails cleanly and closes IPv4 bind',
      () async {
    HttpServer? v6Blocker;
    try {
      v6Blocker = await HttpServer.bind(InternetAddress.loopbackIPv6, 0);
    } catch (_) {
      return; // Host has no IPv6 loopback; skip gracefully.
    }
    addTearDown(() => v6Blocker!.close(force: true));
    final port = v6Blocker.port;

    final auth = LoopbackAuth(
      host: 'localhost',
      path: '/whoop/callback',
      port: port,
      stateLength: 8,
    );

    await expectLater(
      auth.run(
        authorize: (_, _, _) => Uri.parse('https://example.test/auth'),
        open: (_) async => true,
      ),
      throwsA(
        isA<OAuthException>().having(
          (e) => e.message,
          'message',
          contains('already in use'),
        ),
      ),
    );

    // Partial IPv4 bind must have been closed in finally.
    final checkV4 = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    await checkV4.close(force: true);
  });

  test('timeout throws worded OAuthException and cleans up listener', () async {
    final port = await _pickFreePort();
    final auth = LoopbackAuth(
      host: '127.0.0.1',
      path: '/cb',
      port: port,
      stateLength: 8,
    );

    await expectLater(
      auth.run(
        authorize: (_, _, _) => Uri.parse('https://example.test/auth'),
        open: (_) async => true,
        timeout: const Duration(milliseconds: 50),
      ),
      throwsA(
        isA<OAuthException>().having(
          (e) => e.message,
          'message',
          contains('timed out'),
        ),
      ),
    );

    final rebind = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    await rebind.close(force: true);
  });

  test('cancel aborts pending run and frees listener immediately', () async {
    final port = await _pickFreePort();
    final auth = LoopbackAuth(
      host: '127.0.0.1',
      path: '/cb',
      port: port,
      stateLength: 8,
    );

    final opened = Completer<void>();
    final runFuture = auth.run(
      authorize: (_, _, _) => Uri.parse('https://example.test/auth'),
      open: (_) async {
        opened.complete();
        return true;
      },
      timeout: const Duration(seconds: 30),
    );

    await opened.future;
    auth.cancel();

    await expectLater(
      runFuture,
      throwsA(
        isA<OAuthException>().having(
          (e) => e.message,
          'message',
          contains('cancelled'),
        ),
      ),
    );

    final rebind = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    await rebind.close(force: true);
  });

  test('WhoopApi.validateRedirectUri accepts loopback and rejects remote URIs',
      () {
    expect(
      WhoopApi.validateRedirectUri(
        Uri.parse('http://localhost:8719/whoop/callback'),
      ).toString(),
      'http://localhost:8719/whoop/callback',
    );
    expect(
      WhoopApi.validateRedirectUri(
        Uri.parse('http://127.0.0.1:9123/custom/path'),
      ).toString(),
      'http://127.0.0.1:9123/custom/path',
    );

    for (final bad in [
      'https://localhost:8719/whoop/callback',
      'http://example.com:8719/whoop/callback',
      'http://192.168.1.2:8719/whoop/callback',
      'ryme://whoop/callback',
      'http://localhost/whoop/callback',
      'http://localhost:0/whoop/callback',
      'http://localhost:8719',
      'http://localhost:8719/whoop/callback?foo=1',
      'http://localhost:8719/whoop/callback#frag',
      'http://user:pass@localhost:8719/whoop/callback',
    ]) {
      expect(
        () => WhoopApi.validateRedirectUri(Uri.parse(bad)),
        throwsA(isA<WhoopApiException>()),
        reason: 'expected rejection for $bad',
      );
    }
  });
}
