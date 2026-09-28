import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';
import 'package:todo_advanced_backend/services/change_hub.dart';
import 'package:web_socket_channel/io.dart';

import '../../routes/ws.dart' as ws;

/// A socket to the feed, and what it has heard.
final class _Socket {
  _Socket(this.channel) {
    channel.stream.listen(
      (frame) =>
          frames.add(jsonDecode(frame as String) as Map<String, Object?>),
      onDone: closed.complete,
    );
  }

  final IOWebSocketChannel channel;
  final frames = <Map<String, Object?>>[];
  final closed = Completer<void>();

  /// Waits until [count] frames have come, or fails.
  Future<void> heard(int count) async {
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (frames.length < count) {
      if (DateTime.now().isAfter(deadline)) {
        fail('heard ${frames.length} frames, expected $count: $frames');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}

/// `GET /ws` over a real socket, on a port of its own: the feed is signed
/// in, one room per user. App review 2026-09-28 #4: it was open to anyone,
/// and every app heard every user's changes — the kind, the id, the user.
void main() {
  late ChangeHub hub;
  late UserDirectory users;
  late HttpServer server;

  setUp(() async {
    hub = ChangeHub();
    users = UserDirectory();
    final handler = const Pipeline()
        .addMiddleware(provider<ChangeHub>((_) => hub))
        .addMiddleware(provider<UserDirectory>((_) => users))
        .addHandler(ws.onRequest);
    server = await serve(handler, InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() => server.close(force: true));

  /// A socket to the feed; [query] or [headers] sign it in.
  Future<_Socket> open({
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
  }) async {
    final channel = IOWebSocketChannel.connect(
      Uri(
        scheme: 'ws',
        host: InternetAddress.loopbackIPv4.address,
        port: server.port,
        path: '/ws',
        queryParameters: query.isEmpty ? null : query,
      ),
      headers: headers,
    );
    await channel.ready;
    return _Socket(channel);
  }

  test('without a token it is refused — closed with 4401, which a browser '
      'can read — and nothing is registered', () async {
    final socket = await open();

    await socket.closed.future.timeout(const Duration(seconds: 3));
    expect(socket.channel.closeCode, 4401);
    expect(socket.frames, isEmpty);
    expect(hub.clientCount, 0);
  });

  test('a token nobody has — signed out, or from before a restart — is '
      'refused the same way', () async {
    final socket = await open(query: {'token': 'nope'});

    await socket.closed.future.timeout(const Duration(seconds: 3));
    expect(socket.channel.closeCode, 4401);
  });

  test("signed in — a browser's query, or a header — it says how many of "
      "that user's apps listen, and hears that user's changes only", () async {
    final alice = users.login('alice');
    final bob = users.login('bob');
    final alices = await open(query: {'token': alice.token});
    await alices.heard(1);
    final secondOfAlice = await open(
      headers: {'Authorization': 'Bearer ${alice.token}'},
    );
    await secondOfAlice.heard(1);
    final bobs = await open(query: {'token': bob.token});
    await bobs.heard(1);
    expect(alices.frames.single, {'type': 'hello', 'clients': 1});
    expect(secondOfAlice.frames.single, {'type': 'hello', 'clients': 2});
    expect(bobs.frames.single, {'type': 'hello', 'clients': 1});

    hub
      ..recordChanged(
        kind: 'todos',
        id: 'bobs-todo',
        userId: 'bob',
        at: DateTime.utc(2026, 9, 28),
      )
      ..recordChanged(
        kind: 'notes',
        id: 'alices-note',
        userId: 'alice',
        at: DateTime.utc(2026, 9, 28),
      );
    await alices.heard(2);
    await secondOfAlice.heard(2);
    await bobs.heard(2);
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(
      [for (final frame in alices.frames.skip(1)) frame['id']],
      ['alices-note'],
    );
    expect(
      [for (final frame in secondOfAlice.frames.skip(1)) frame['id']],
      ['alices-note'],
    );
    expect(
      [for (final frame in bobs.frames.skip(1)) frame['id']],
      ['bobs-todo'],
    );

    for (final socket in [alices, secondOfAlice, bobs]) {
      await socket.channel.sink.close();
    }
  });
}
