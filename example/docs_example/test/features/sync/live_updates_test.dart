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

  // QA 2026-09-28 F4: a token the backend does not know any more was
  // retried for ever, with backoff and silently — 23 refusals in 11 minutes.
  group('a refused sign-in (4401)', () {
    late String current;
    late List<String?> rejected;
    late List<FakeFeedChannel> sockets;
    late List<Uri> addresses;
    late LiveUpdates feed;

    setUp(() {
      current = 'stale';
      rejected = [];
      sockets = [];
      addresses = [];
      feed = LiveUpdates(
        backendUrl: Uri.parse('http://localhost:8080'),
        kinds: const {'todos'},
        onChanged: (kind) async => pulled.add(kind),
        log: log,
        token: () async => current,
        renewToken: (was) async {
          rejected.add(was);
          current = 'fresh';
          return true;
        },
        connect: (url) {
          addresses.add(url);
          final socket = FakeFeedChannel();
          sockets.add(socket);
          return socket;
        },
        debounce: const Duration(milliseconds: 10),
      );
    });

    tearDown(() => feed.close());

    Future<void> waitFor(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(done(), isTrue);
    }

    test('signs in again and reconnects at once with the new token — well '
        'before the listener\'s backoff — and the status says why', () async {
      await feed.setEnabled(enabled: true);
      await waitFor(() => addresses.isNotEmpty);
      expect(addresses.single.queryParameters['token'], 'stale');

      final clock = Stopwatch()..start();
      sockets.single.refuse();
      await waitFor(() => sockets.length == 2);
      expect(clock.elapsed, lessThan(const Duration(milliseconds: 500)));
      expect(rejected, ['stale'], reason: 'the token the handshake carried');
      expect(addresses.last.queryParameters['token'], 'fresh');
      expect(
        lines(),
        contains('Live updates: the sign-in expired — signing in again'),
      );

      sockets.last.emit(jsonEncode({'type': 'hello', 'clients': 1}));
      await waitFor(() => feed.value.state == LiveUpdatesState.connected);
    });

    test('refused again right after: no second renewal — the listener\'s '
        'backoff tries, and the status says the sign-in expired', () async {
      await feed.setEnabled(enabled: true);
      await waitFor(() => addresses.isNotEmpty);
      sockets.single.refuse();
      await waitFor(() => sockets.length == 2);

      sockets.last.refuse();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rejected, hasLength(1));
      expect(sockets, hasLength(2), reason: 'no reconnection at once');
      expect(feed.value.state, LiveUpdatesState.refused);
      expect(feed.value.description, contains('the sign-in expired'));
    });
  });

  // QA 2026-09-28 F11: the server sends a change to every app of its
  // user, the writer's included: each push cost a pull of its own row and a
  // "Live update — 1 received" told as a change "elsewhere". The backend's
  // `changed` frame names the device that wrote (package round C), and the
  // listener hands the wakes of a run over (`onWakeEvent`): a run whose
  // wakes all name this device is its own write coming back.
  group('the device a frame names', () {
    setUp(() async {
      await live.close();
      live = LiveUpdates(
        backendUrl: Uri.parse('http://localhost:8080'),
        kinds: const {'todos', 'notes'},
        onChanged: (kind) async => pulled.add(kind),
        log: log,
        device: 'A',
        connect: (_) => channel,
        debounce: const Duration(milliseconds: 10),
      );
      await connect();
    });

    Future<void> frames(List<Map<String, Object?>> sent) async {
      for (final frame in sent) {
        channel.emit(
          jsonEncode({'type': 'changed', 'kind': 'todos', ...frame}),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }

    test("this device's own write coming back wakes nothing", () async {
      await frames([
        {'id': 'mine', 'device': 'A'},
      ]);
      expect(pulled, isEmpty);
      expect(
        lines(),
        contains("Woken by this device's own change of todos: nothing to pull"),
      );
    });

    test("another device's write wakes its kind", () async {
      await frames([
        {'id': 'theirs', 'device': 'B'},
      ]);
      expect(pulled, ['todos']);
    });

    test('a burst of its own writes and another device\'s is one pull; a '
        'frame that names no device may be anybody\'s, and pulls', () async {
      await frames([
        {'id': 'mine', 'device': 'A'},
        {'id': 'mine-too', 'device': 'A'},
        {'id': 'theirs', 'device': 'B'},
      ]);
      expect(pulled, ['todos']);
      pulled.clear();

      await frames([
        {'id': 'somebody'},
      ]);
      expect(pulled, ['todos']);
    });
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
    expect(lines(), contains('Woken by the server: todos changed'));
  });

  // App review 2026-09-28 #9: the feed pulled the kinds one after the
  // other, so a pull of the todos that waited — for a conflict's answer —
  // held the notes' live updates too.
  // QA round 3's N4: the catch-up after connecting is one call of every
  // kind — one run in the sync log — so a kind it waits for holds it, and
  // the wakes that come meanwhile wait for it; after it, a kind's pull that
  // waits holds up that kind only.
  test('a burst of frames becomes one pull per kind; the catch-up is one '
      'call of every kind, which the wakes that come meanwhile wait for; '
      'after it, a kind\'s pull that waits holds up that kind only', () async {
    final order = <String>[];
    var todos = Completer<void>();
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
    // The catch-up: every kind at once, the todos held.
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
    expect(order, isEmpty, reason: 'the wakes wait for the catch-up');

    todos.complete();
    todos = Completer<void>();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    // The catch-up ends, then each kind's burst is one pull: the todos'
    // held again, the notes' done.
    expect(order, [
      'todos done',
      'todos started',
      'notes started',
      'notes done',
    ]);
    order.clear();

    // The todos' pull still waits: a notes change is pulled at once.
    channel.emit(
      jsonEncode({'type': 'changed', 'kind': 'notes', 'id': 'note-2'}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(order, ['notes started', 'notes done']);

    todos.complete();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(order, ['notes started', 'notes done', 'todos done']);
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
