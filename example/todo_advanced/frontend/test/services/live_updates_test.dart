import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/services/live_updates.dart';

import '../helpers/fake_feed_channel.dart';

void main() {
  // The feed follows the app lifecycle: it closes while the app is not on
  // screen.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFeedChannel channel;
  late List<String> pulled;
  late int caughtUp;
  late List<String> logged;
  late LiveUpdates live;

  LiveUpdates build({String? userId}) => LiveUpdates(
    backendUrl: Uri.parse('http://localhost:8080'),
    userId: userId,
    onChanged: (kind) async => pulled.add(kind),
    onReconnected: () async => caughtUp++,
    log: logged.add,
    connect: (_) => channel,
    debounce: const Duration(milliseconds: 10),
  );

  /// Switches [feed] on and lets the catch-up after connecting run, so what
  /// a test sends next is news.
  Future<void> connect([LiveUpdates? feed]) async {
    await (feed ?? live).setEnabled(value: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(caughtUp, 1);
  }

  setUp(() {
    channel = FakeFeedChannel();
    pulled = [];
    caughtUp = 0;
    logged = [];
    live = build();
  });

  tearDown(() => live.dispose());

  test('starts off and opens nothing until switched on', () {
    expect(live.state, LiveUpdatesState.off);
    expect(live.description, contains('off'));
  });

  test('a hello frame reports connected and counts the other apps', () async {
    await live.setEnabled(value: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 2}));
    await Future<void>.delayed(Duration.zero);

    expect(live.state, LiveUpdatesState.connected);
    expect(live.connectedClients, 2);
    expect(live.description, contains('2 apps online'));
  });

  test('connecting catches up once, and a frame that arrives before that is '
      'part of it', () async {
    await live.setEnabled(value: true);
    channel.emit(
      jsonEncode({'type': 'changed', 'kind': 'todos', 'id': 'todo-1'}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(caughtUp, 1);
    expect(pulled, isEmpty);
  });

  test('a changed frame pulls that kind and logs why', () async {
    await connect();
    channel.emit(
      jsonEncode({
        'type': 'changed',
        'kind': 'todos',
        'id': 'todo-1',
        'at': '2026-09-20T10:00:00.000Z',
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(pulled, ['todos']);
    expect(logged, contains('Woken by server: todos changed elsewhere'));
  });

  test(
    'a burst of frames becomes one pull per kind, one after the other',
    () async {
      final order = <String>[];
      final todos = Completer<void>();
      live.dispose();
      live = LiveUpdates(
        backendUrl: Uri.parse('http://localhost:8080'),
        onChanged: (kind) async {
          order.add('$kind started');
          if (kind == 'todos') await todos.future;
          order.add('$kind done');
        },
        onReconnected: () async => caughtUp++,
        log: logged.add,
        connect: (_) => channel,
        debounce: const Duration(milliseconds: 10),
      );
      await connect();

      for (var i = 0; i < 5; i++) {
        channel.emit(
          jsonEncode({'type': 'changed', 'kind': 'todos', 'id': 'todo-$i'}),
        );
      }
      channel.emit(
        jsonEncode({'type': 'changed', 'kind': 'notes', 'id': 'note-1'}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(order, ['todos started']);

      todos.complete();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(order, [
        'todos started',
        'todos done',
        'notes started',
        'notes done',
      ]);
    },
  );

  group('signed in as one user', () {
    late LiveUpdates alices;

    setUp(() => alices = build(userId: 'alice'));

    tearDown(() => alices.dispose());

    test('a change of another user wakes nobody', () async {
      await connect(alices);
      channel.emit(
        jsonEncode({
          'type': 'changed',
          'kind': 'todos',
          'userId': 'bob',
          'id': 'todo-1',
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      // His change would not be in her pull anyway; the request is saved.
      expect(pulled, isEmpty);
      expect(logged.where((line) => line.startsWith('Woken')), isEmpty);
    });

    test('a change of her own pulls, and so does one that names nobody — a '
        'server from before users', () async {
      await connect(alices);
      channel
        ..emit(
          jsonEncode({
            'type': 'changed',
            'kind': 'todos',
            'userId': 'alice',
            'id': 'todo-1',
          }),
        )
        ..emit(
          jsonEncode({'type': 'changed', 'kind': 'notes', 'id': 'note-1'}),
        );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      expect(pulled, ['todos', 'notes']);
    });
  });

  test('a frame that is not JSON, or has no kind, is ignored', () async {
    await connect();
    channel
      ..emit('not json at all')
      ..emit(jsonEncode({'type': 'changed'}))
      ..emit(jsonEncode({'type': 'something-else', 'kind': 'todos'}));
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(pulled, isEmpty);
  });

  test('a dropped socket goes to reconnecting, not to off', () async {
    await live.setEnabled(value: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await Future<void>.delayed(Duration.zero);

    channel.drop();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(live.state, LiveUpdatesState.reconnecting);
    expect(live.enabled, isTrue);
    expect(logged.any((line) => line.contains('retrying in')), isTrue);
  });

  test('switching off closes the socket and stops reconnecting', () async {
    await live.setEnabled(value: true);
    await live.setEnabled(value: false);

    expect(live.state, LiveUpdatesState.off);
    expect(channel.closed, isTrue);

    channel.emit(jsonEncode({'type': 'changed', 'kind': 'todos'}));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(pulled, isEmpty);
  });
}
