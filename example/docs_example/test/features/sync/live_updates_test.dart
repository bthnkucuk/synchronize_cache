import 'dart:async';
import 'dart:convert';

import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_feed_channel.dart';

/// The backend's `/ws` feed: what its frames wake, and what they do not.
void main() {
  // The feed follows the app lifecycle: it closes while the app is not on
  // screen.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFeedChannel channel;
  late List<String> pulled;
  late SyncLog log;
  late LiveUpdates live;

  LiveUpdates build({
    String? userId,
    Future<void> Function(String kind)? onChanged,
  }) => LiveUpdates(
    backendUrl: Uri.parse('http://localhost:8080'),
    userId: userId,
    kinds: const {'todos', 'notes'},
    onChanged: onChanged ?? (kind) async => pulled.add(kind),
    log: log,
    connect: (_) => channel,
    debounce: const Duration(milliseconds: 10),
  );

  Iterable<String> lines() => log.value.map((entry) => entry.message);

  /// Switches [feed] on and lets the catch-up after connecting run — a pull
  /// of every kind — so what a test sends next is news.
  Future<void> connect([LiveUpdates? feed]) async {
    await (feed ?? live).setEnabled(enabled: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(pulled, unorderedEquals(['todos', 'notes']));
    pulled.clear();
  }

  setUp(() {
    channel = FakeFeedChannel();
    pulled = [];
    log = SyncLog();
    live = build();
  });

  tearDown(() async {
    await live.close();
    await log.close();
  });

  test('the feed is at /ws, over wss for an https backend', () {
    expect(
      LiveUpdates.feedUrl(Uri.parse('http://localhost:8080')),
      Uri.parse('ws://localhost:8080/ws'),
    );
    expect(
      LiveUpdates.feedUrl(Uri.parse('https://api.example.com')),
      Uri.parse('wss://api.example.com/ws'),
    );
  });

  test('starts off and opens nothing until switched on', () {
    expect(live.value.state, LiveUpdatesState.off);
    expect(live.value.description, contains('off'));
    expect(channel.sent, isEmpty);
  });

  test('a hello frame reports connected and counts the other apps', () async {
    await live.setEnabled(enabled: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 2}));
    await Future<void>.delayed(Duration.zero);

    expect(live.value.state, LiveUpdatesState.connected);
    expect(live.value.clients, 2);
    expect(live.value.description, contains('2 apps online'));
  });

  test('connecting catches up once, and a frame that arrives before that is '
      'part of it', () async {
    await live.setEnabled(enabled: true);
    channel.emit(
      jsonEncode({'type': 'changed', 'kind': 'todos', 'id': 'todo-1'}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    // One pull of each kind: the frame did not add one of its own.
    expect(pulled, unorderedEquals(['todos', 'notes']));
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
    expect(lines(), contains('Woken by the server: todos changed elsewhere'));
  });

  // App review 2026-09-28 #9: the feed pulled the kinds one after the
  // other, so a pull of the todos that waited — for a conflict's answer —
  // held the notes' live updates too.
  test('a burst of frames becomes one pull per kind, and a kind\'s pull '
      'that waits holds up that kind only', () async {
    final order = <String>[];
    final todos = Completer<void>();
    await live.close();
    live = build(
      onChanged: (kind) async {
        order.add('$kind started');
        if (kind == 'todos') await todos.future;
        order.add('$kind done');
      },
    );
    await live.setEnabled(enabled: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    // The catch-up: the notes go, the todos wait.
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(
      order,
      unorderedEquals(['todos started', 'notes started', 'notes done']),
    );
    order.clear();

    for (var i = 0; i < 5; i++) {
      channel.emit(
        jsonEncode({'type': 'changed', 'kind': 'todos', 'id': 'todo-$i'}),
      );
    }
    channel.emit(
      jsonEncode({'type': 'changed', 'kind': 'notes', 'id': 'note-1'}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    // The notes are pulled again at once; the todos wait their turn.
    expect(order, ['notes started', 'notes done']);

    todos.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(order, [
      'notes started',
      'notes done',
      'todos done',
      'todos started',
      'todos done',
    ]);
  });

  group('signed in as one user', () {
    late LiveUpdates alices;

    setUp(() => alices = build(userId: 'alice'));

    tearDown(() => alices.close());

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
      expect(lines().where((line) => line.startsWith('Woken')), isEmpty);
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
    await live.setEnabled(enabled: true);
    channel.emit(jsonEncode({'type': 'hello', 'clients': 1}));
    await Future<void>.delayed(Duration.zero);

    channel.drop();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(live.value.state, LiveUpdatesState.reconnecting);
    expect(live.enabled, isTrue);
    expect(lines().any((line) => line.contains('retrying in')), isTrue);
  });

  test('dropping the connection — the network going away — is a '
      'reconnect, too', () async {
    await connect();

    live.dropConnection();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(channel.closed, isTrue);
    expect(live.value.state, LiveUpdatesState.reconnecting);
  });

  test('switching off closes the socket and stops reconnecting', () async {
    await live.setEnabled(enabled: true);
    await live.setEnabled(enabled: false);

    expect(live.value.state, LiveUpdatesState.off);
    expect(channel.closed, isTrue);

    channel.emit(jsonEncode({'type': 'changed', 'kind': 'todos'}));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(pulled, isEmpty);
    expect(lines().last, 'Live updates switched off');
  });
}
