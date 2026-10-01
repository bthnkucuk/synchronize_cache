import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/auth/user_directory.dart';
import 'package:demo_backend/models/todo.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/change_hub.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/services/socket_io_feed.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:test/test.dart';
import 'package:web_socket_channel/io.dart';

import '../../routes/socket_io/index.dart' as socket_io;

const _timeout = Duration(seconds: 3);

/// A transport to the feed, spoken by hand: Engine.IO's text frames as they
/// were sent and heard.
final class _Raw {
  new(this.channel) {
    channel.stream.listen(
      (frame) => _heard.add('$frame'),
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
    );
  }

  final IOWebSocketChannel channel;
  final List<String> _heard = [];
  int _read = 0;

  /// Completes when the server closed the transport.
  final closed = Completer<void>();

  /// Every frame heard so far.
  List<String> get heard => List.unmodifiable(_heard);

  /// The next frame not read yet, waited for — or a failure.
  Future<String> next() async {
    final deadline = DateTime.now().add(_timeout);
    while (_heard.length <= _read) {
      if (DateTime.now().isAfter(deadline)) {
        fail('heard nothing after ${_heard.take(_read).toList()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return _heard[_read++];
  }

  void send(String frame) => channel.sink.add(frame);

  Future<void> close() => channel.sink.close();
}

/// `/socket_io/` — the live change feed in socket.io's shape, beside `/ws` —
/// over a real socket, on a port of its own: Engine.IO v4 and Socket.IO v5
/// over the WebSocket transport, signed in by the CONNECT's auth payload,
/// one room per user.
void main() {
  late SocketIoFeed feed;
  late UserDirectory users;
  late SimulationService simulation;
  late HttpServer server;

  setUp(() async {
    feed = SocketIoFeed();
    users = UserDirectory();
    simulation = SimulationService(
      TodoRepository(),
      NoteRepository(),
      AttachmentStore(),
    );
    final handler = const Pipeline()
        .addMiddleware(provider<SocketIoFeed>((_) => feed))
        .addMiddleware(provider<UserDirectory>((_) => users))
        .addMiddleware(provider<SimulationService>((_) => simulation))
        .addHandler(socket_io.onRequest);
    server = await serve(handler, InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await feed.close();
    await server.close(force: true);
  });

  Uri address([Map<String, String> query = const {}]) => Uri(
    scheme: 'ws',
    host: InternetAddress.loopbackIPv4.address,
    port: server.port,
    path: '/socket_io/',
    queryParameters: {'EIO': '4', 'transport': 'websocket', ...query},
  );

  /// A transport, past Engine.IO's handshake; [open] is what the handshake
  /// said.
  Future<({_Raw raw, Map<String, Object?> open})> handshake({
    Map<String, String> query = const {},
    Map<String, String> headers = const {},
  }) async {
    final channel = IOWebSocketChannel.connect(
      address(query),
      headers: headers,
    );
    await channel.ready;
    final raw = _Raw(channel);
    addTearDown(raw.close);
    final first = await raw.next();
    expect(first, startsWith('0'));
    return (
      raw: raw,
      open: (jsonDecode(first.substring(1)) as Map).cast<String, Object?>(),
    );
  }

  /// Connects the namespace `/` with [auth], and says what came back.
  Future<String> connect(_Raw raw, [Map<String, Object?>? auth]) {
    raw.send(auth == null ? '40' : '40${jsonEncode(auth)}');
    return raw.next();
  }

  Map<String, Object?> payloadOf(String packet, String prefix) {
    expect(packet, startsWith(prefix));
    return (jsonDecode(packet.substring(prefix.length)) as Map)
        .cast<String, Object?>();
  }

  /// The event `42["name", data]`: its name and its data.
  (String, Object?) eventOf(String packet) {
    expect(packet, startsWith('42['));
    final args = jsonDecode(packet.substring(2)) as List;
    return (args.first as String, args.length > 1 ? args[1] : null);
  }

  group('the handshake', () {
    test("Engine.IO's open packet: a session id, no upgrades — the "
        'WebSocket is the transport — and the heartbeat\'s times; nobody is '
        'in a room before a CONNECT', () async {
      final (:raw, :open) = await handshake();

      expect(open['sid'], isA<String>());
      expect((open['sid']! as String).isNotEmpty, isTrue);
      expect(open['upgrades'], isEmpty);
      expect(open['pingInterval'], 25000);
      expect(open['pingTimeout'], 20000);
      expect(open['maxPayload'], SocketIoFeed.maxPayload);
      expect(feed.clientCount, 0);
      expect(raw.closed.isCompleted, isFalse);
    });

    test('not Engine.IO 4, not the websocket transport, or a session it does '
        "not have: Engine.IO's error, and no upgrade", () async {
      final client = HttpClient();
      addTearDown(client.close);

      /// The status and the body of a GET with [query].
      Future<List<Object?>> get(Map<String, String> query) async {
        final request = await client.getUrl(
          Uri.parse(
            'http://${InternetAddress.loopbackIPv4.address}:${server.port}',
          ).replace(path: '/socket_io/', queryParameters: query),
        );
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        return [response.statusCode, jsonDecode(body)];
      }

      expect(await get({'EIO': '3', 'transport': 'websocket'}), [
        400,
        {'code': 5, 'message': 'Unsupported protocol version'},
      ]);
      expect(await get({'EIO': '4', 'transport': 'polling'}), [
        400,
        {'code': 0, 'message': 'Transport unknown'},
      ]);
      expect(await get({'EIO': '4', 'transport': 'websocket', 'sid': 'x'}), [
        400,
        {'code': 1, 'message': 'Session ID unknown'},
      ]);
    });
  });

  group('signing in', () {
    test('a CONNECT with the token of POST /auth/login joins its user\'s '
        "room and is told its socket's id", () async {
      final alice = users.login('alice');
      final (:raw, open: _) = await handshake();

      final answer = await connect(raw, {'token': alice.token});

      expect(payloadOf(answer, '40')['sid'], isA<String>());
      expect(feed.clientCountOf('alice'), 1);
      expect(feed.clientCount, 1);
    });

    test('without a token, or with one the server does not know — signed '
        'out, or from before a restart — the CONNECT is refused with '
        "socket.io's CONNECT_ERROR, and nothing is registered", () async {
      final (:raw, open: _) = await handshake();

      final none = await connect(raw);
      final unknown = await connect(raw, {'token': 'nope'});

      for (final answer in [none, unknown]) {
        expect(payloadOf(answer, '44')['message'], startsWith('Sign in first'));
      }
      expect(feed.clientCount, 0);
    });

    test("the handshake's ?token= or Authorization header signs in a "
        "CONNECT whose auth payload has none — /ws's ways", () async {
      final alice = users.login('alice');
      final (raw: byQuery, open: _) = await handshake(
        query: {'token': alice.token},
      );
      final (raw: byHeader, open: _) = await handshake(
        headers: {'Authorization': 'Bearer ${alice.token}'},
      );

      expect(await connect(byQuery), startsWith('40{'));
      expect(await connect(byHeader), startsWith('40{'));
      expect(feed.clientCountOf('alice'), 2);
    });

    test('/simulate/refuse_feed: the armed CONNECTs of the caller are refused '
        'as an unknown token is; the next — same token — is accepted; '
        "another user's never is refused", () async {
      final alice = users.login('alice');
      final bob = users.login('bob');
      simulation.refuseNextFeeds(user: 'alice', count: 2);
      final (:raw, open: _) = await handshake();
      final (raw: bobs, open: _) = await handshake();

      expect(await connect(raw, {'token': alice.token}), startsWith('44{'));
      expect(await connect(bobs, {'token': bob.token}), startsWith('40{'));
      expect(await connect(raw, {'token': alice.token}), startsWith('44{'));
      expect(await connect(raw, {'token': alice.token}), startsWith('40{'));
      expect(users.userOf(alice.token), 'alice', reason: 'the token is good');
    });

    test('a namespace other than / is refused: it does not exist', () async {
      final alice = users.login('alice');
      final (:raw, open: _) = await handshake();

      raw.send('40/admin,${jsonEncode({'token': alice.token})}');

      expect(payloadOf(await raw.next(), '44/admin,'), {
        'message': 'Invalid namespace',
      });
      expect(feed.clientCount, 0);
    });
  });

  group('the changes', () {
    test("a change reaches its user's apps — as sync:wake with the kind, "
        'the user, the record, the time and the device — and nobody '
        "else's", () async {
      final alice = users.login('alice');
      final bob = users.login('bob');
      final (raw: alices, open: _) = await handshake();
      final (raw: bobs, open: _) = await handshake();
      await connect(alices, {'token': alice.token});
      await connect(bobs, {'token': bob.token});

      feed
        ..recordChanged(
          kind: 'todos',
          id: 'bobs-todo',
          userId: 'bob',
          at: DateTime.utc(2026, 10),
        )
        ..recordChanged(
          kind: 'readings',
          id: 'alices-reading',
          userId: 'alice',
          at: DateTime.utc(2026, 10, 1, 12).toLocal(),
          device: 'LAB',
        );

      final (event, change) = eventOf(await alices.next());
      expect(event, 'sync:wake');
      expect(change, {
        'kind': 'readings',
        'userId': 'alice',
        'id': 'alices-reading',
        'at': '2026-10-01T12:00:00.000Z',
        'device': 'LAB',
      });
      final (_, bobsChange) = eventOf(await bobs.next());
      expect(bobsChange, isNot(contains('device')));
      expect((bobsChange! as Map)['id'], 'bobs-todo');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        alices.heard,
        hasLength(3),
        reason: "the open, the CONNECT's answer, her change — not bob's",
      );
    });

    test(
      'wired as the server wires it — the hub tells the feed — a write '
      'through a repository reaches the socket.io apps of its user',
      () async {
        final alice = users.login('alice');
        final (:raw, open: _) = await handshake();
        await connect(raw, {'token': alice.token});
        final hub = ChangeHub(alsoTell: [feed.recordChanged]);

        TodoRepository(onChanged: hub.recordChanged).create(
          Todo(
            id: 'todo-1',
            userId: 'alice',
            title: 'Written elsewhere',
            updatedAt: DateTime.utc(2026, 10),
            deviceId: 'LAB',
          ),
        );

        final (event, change) = eventOf(await raw.next());
        expect(event, 'sync:wake');
        expect(change, containsPair('id', 'todo-1'));
        expect(change, containsPair('device', 'LAB'));
      },
    );

    test('a DISCONNECT leaves the room, and so does a closed transport; a '
        'refused or unconnected transport hears nothing', () async {
      final alice = users.login('alice');
      final (raw: leaving, open: _) = await handshake();
      final (raw: closing, open: _) = await handshake();
      final (raw: refused, open: _) = await handshake();
      await connect(leaving, {'token': alice.token});
      await connect(closing, {'token': alice.token});
      await connect(refused, {'token': 'nope'});
      expect(feed.clientCountOf('alice'), 2);

      leaving.send('41');
      await closing.close();
      final deadline = DateTime.now().add(_timeout);
      while (feed.clientCountOf('alice') > 0 &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      feed.recordChanged(
        kind: 'todos',
        id: 'todo-1',
        userId: 'alice',
        at: DateTime.utc(2026, 10),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(feed.clientCountOf('alice'), 0);
      expect(leaving.heard, hasLength(2));
      expect(refused.heard, hasLength(2));
    });
  });

  group('the heartbeat', () {
    setUp(() async {
      await feed.close();
      feed = SocketIoFeed(
        pingInterval: const Duration(milliseconds: 100),
        pingTimeout: const Duration(milliseconds: 100),
        connectTimeout: const Duration(milliseconds: 300),
      );
    });

    test('the server pings; an app that answers stays, one that does not is '
        'closed and leaves its room', () async {
      final alice = users.login('alice');
      final (raw: answering, open: _) = await handshake();
      final (raw: silent, open: _) = await handshake();
      await connect(answering, {'token': alice.token});
      await connect(silent, {'token': alice.token});

      // Three pings answered, one by one.
      for (var i = 0; i < 3; i++) {
        expect(await answering.next(), '2');
        answering.send('3');
      }
      await silent.closed.future.timeout(_timeout);

      expect(answering.closed.isCompleted, isFalse);
      expect(feed.clientCountOf('alice'), 1);
      expect(silent.heard.where((frame) => frame == '2'), isNotEmpty);
    });

    test('a transport that connects no namespace in time is closed', () async {
      final (:raw, open: _) = await handshake();

      // Its pings answered all the while: it is the CONNECT that is missing.
      final answering = Timer.periodic(
        const Duration(milliseconds: 20),
        (_) => raw.send('3'),
      );
      addTearDown(answering.cancel);

      await raw.closed.future.timeout(_timeout);
      expect(feed.clientCount, 0);
    });
  });

  test("the wake listener's client — socket_io_client 3, the websocket "
      'transport — connects with its auth payload and hears sync:wake; it '
      'reads a refusal as connect_error', () async {
    final alice = users.login('alice');
    io.Socket open(Map<String, Object?> auth) {
      final socket = io.io(
        'http://${InternetAddress.loopbackIPv4.address}:${server.port}',
        io.OptionBuilder()
            .setTransports(['websocket'])
            .setPath('/socket_io')
            .enableForceNew()
            .disableReconnection()
            .setAuth(auth)
            .build(),
      );
      addTearDown(socket.dispose);
      return socket;
    }

    final connected = Completer<void>();
    final woken = Completer<Object?>();
    open({'token': alice.token})
      ..onConnect((_) {
        if (!connected.isCompleted) connected.complete();
      })
      ..on('sync:wake', (data) {
        if (!woken.isCompleted) woken.complete(data);
      });
    await connected.future.timeout(_timeout);
    feed.recordChanged(
      kind: 'readings',
      id: 'r1',
      userId: 'alice',
      at: DateTime.utc(2026, 10),
      device: 'LAB',
    );
    expect(await woken.future.timeout(_timeout), {
      'kind': 'readings',
      'userId': 'alice',
      'id': 'r1',
      'at': '2026-10-01T00:00:00.000Z',
      'device': 'LAB',
    });

    final refused = Completer<Object?>();
    open({'token': 'nope'}).onConnectError((error) {
      if (!refused.isCompleted) refused.complete(error);
    });
    final error = await refused.future.timeout(_timeout);
    expect(error, isA<Map<dynamic, dynamic>>());
    expect((error! as Map)['message'], startsWith('Sign in first'));
  });
}
