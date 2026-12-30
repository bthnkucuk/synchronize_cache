// What a WebSocket feed signed in with a token in its URL tells about that
// token when the handshake fails — the security pass of 2026-10-02.
//
// A browser can sign a WebSocket in only with the URL's query
// (`WebSocketAuth.query`), and apps pass the same auth to every platform. On
// dart:io a handshake that is not upgraded fails with "Connection to
// 'http://host/ws?token=…' was not upgraded to websocket": the reason the
// listener reports, shows in its status and writes to its log.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../support/fake_feed_server.dart';

const _timeout = Duration(seconds: 5);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The test binding answers every HTTP request with a mock; these tests
  // talk to a real server on the loopback interface.
  late HttpOverrides? mocked;
  setUpAll(() {
    mocked = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = mocked);

  late FakeFeedServer server;
  final channels = <WebSocketWakeChannel>[];

  setUp(() async => server = await FakeFeedServer.start());

  tearDown(() async {
    for (final channel in channels) {
      await channel.dispose();
    }
    channels.clear();
    await server.close();
  });

  WebSocketWakeChannel open(String token) {
    final channel = WebSocketWakeChannel(
      url: server.url,
      parse: (_) => null,
      authProvider: () async => WebSocketAuth(query: {'token': token}),
    );
    channels.add(channel);
    return channel;
  }

  Future<WakeChannelDisconnected> refusedWith(int status, String token) {
    server.refuseWith = status;
    final channel = open(token);
    final disconnected = channel.events
        .firstWhere((event) => event is WakeChannelDisconnected)
        .timeout(_timeout);
    unawaited(channel.connect());
    return disconnected.then((event) => event as WakeChannelDisconnected);
  }

  test('a handshake a proxy answers 502 does not repeat the token', () async {
    const token = 'a3f9c2e1b7d04f6a8c5e9b1d2f7a6c3e';

    final event = await refusedWith(HttpStatus.badGateway, token);

    expect(event.reason, isNot(contains(token)));
    expect(event.reason, contains('502'), reason: 'still says what happened');
  });

  test('nor does one refused with 401, which still counts as a refusal; nor '
      'the token as the URL encodes it', () async {
    // A token with characters a query encodes: base64's `+`, `/` and `=`.
    const token = 'eyJ0b2tlbiI6dHJ1ZX0+/abc=';

    final event = await refusedWith(HttpStatus.unauthorized, token);

    expect(event.refused, isTrue);
    for (final form in [
      token,
      Uri.encodeQueryComponent(token),
      Uri.encodeComponent(token),
    ]) {
      expect(event.reason, isNot(contains(form)));
    }
  });

  test('a shorter query value that appears inside the token does not break '
      'redaction', () async {
    const token = 'eyJhbGciOiJIUzI2NiJ9_SUPER_SECRET_TOKEN';
    server.refuseWith = HttpStatus.unauthorized;
    final channel = WebSocketWakeChannel(
      url: server.url,
      parse: (_) => null,
      authProvider: () =>
          const WebSocketAuth(query: {'v': '2', 'token': token}),
    );
    channels.add(channel);

    final disconnected = channel.events
        .firstWhere((event) => event is WakeChannelDisconnected)
        .timeout(_timeout);
    unawaited(channel.connect());
    final event = (await disconnected) as WakeChannelDisconnected;

    expect(event.refused, isTrue);
    expect(event.reason, isNot(contains('SUPER_SECRET_TOKEN')));
    expect(event.reason, isNot(contains(token)));
  });
}
