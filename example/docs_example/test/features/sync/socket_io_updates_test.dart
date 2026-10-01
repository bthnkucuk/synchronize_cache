import 'dart:convert';

import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/cubit/socket_io_updates.dart';
import 'package:docs_example/features/sync/cubit/sync_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/socket_io_test_server.dart';
import '../../helpers/sync_harness.dart' show until;

/// The readings' live updates over socket.io (case L6): the wake listener's
/// `SocketIoWakeChannel`, as the demo configures it, against the demo
/// backend's own socket.io feed — served on a port of the test's over the
/// backend in memory.
void main() {
  // The listener follows the app's lifecycle through the binding.
  TestWidgetsFlutterBinding.ensureInitialized();
  SocketIoTestServer.realHttp();

  late FakeBackend backend;
  late SocketIoTestServer server;
  late SyncLog log;
  late NetworkSwitch network;
  late String token;
  late List<Set<String>> woken;
  late List<Set<String>> caughtUp;
  final feeds = <SocketIoUpdates>[];

  Future<String> login(String user) async {
    final response = await backend.client.post(
      Uri.parse('http://backend.test/auth/login'),
      body: jsonEncode({'user': user}),
    );
    return (jsonDecode(response.body) as Map<String, Object?>)['token']!
        as String;
  }

  setUp(() async {
    backend = FakeBackend();
    server = await SocketIoTestServer.start(backend);
    log = SyncLog();
    network = NetworkSwitch();
    token = await login('alice');
    woken = [];
    caughtUp = [];
  });

  tearDown(() async {
    for (final feed in feeds) {
      await feed.close();
    }
    feeds.clear();
    await server.close();
    await log.close();
    await network.close();
  });

  SocketIoUpdates follow({Future<bool> Function(String? rejected)? renew}) {
    final feed = SocketIoUpdates(
      backendUrl: server.url,
      kinds: const {'readings'},
      onChanged: (kinds) async => woken.add(kinds),
      onCatchUp: (kinds) async => caughtUp.add(kinds),
      log: log,
      network: network,
      device: 'A',
      token: () async => token,
      renewToken: renew,
      debounce: const Duration(milliseconds: 20),
      reconnectionDelay: const Duration(milliseconds: 200),
    );
    feeds.add(feed);
    return feed;
  }

  Map<String, Object?> reading(String id, {String device = 'LAB'}) => {
    'id': id,
    'sensor': 'thermometer',
    'value': 21.5,
    'taken_at': '2026-10-01T12:00:00.000Z',
    'device_id': device,
  };

  Iterable<String> lines() => log.value.map((entry) => entry.message);

  test("on the backend's own origin and the path /socket_io, signed in with "
      "the user's token: it catches up, and a reading another device writes "
      'wakes the readings — a todo, nothing here', () async {
    final feed = follow();

    await feed.setEnabled(enabled: true);
    await until(() => feed.link.value.state == WakeLinkState.connected);
    await until(() => caughtUp.isNotEmpty);
    expect(server.feed.clientCountOf('alice'), 1);
    expect(caughtUp, [
      {'readings'},
    ]);

    backend
      ..write('todos', {
        'id': 't1',
        'title': 'Written elsewhere',
        'device_id': 'LAB',
      }, userId: 'alice')
      ..write('readings', reading('r1'), userId: 'alice');
    await until(() => woken.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(woken, [
      {'readings'},
    ]);
    expect(lines(), contains('Live updates (socket.io) connected'));
    expect(
      lines(),
      contains('Woken by the server over socket.io: readings changed'),
    );
  });

  test("a wake of this device's own write pulls nothing", () async {
    final feed = follow();
    await feed.setEnabled(enabled: true);
    await until(() => caughtUp.isNotEmpty);

    backend.write('readings', reading('r1', device: 'A'), userId: 'alice');
    await until(
      () => lines().any(
        (line) => line.startsWith("Woken by this device's own change"),
      ),
    );

    expect(woken, isEmpty);
  });

  test('refused — /simulate/refuse_feed, as an expired sign-in is — it signs '
      'in again with the token the refused handshake carried, and connects '
      'at once with the new one', () async {
    await backend.client.post(
      Uri.parse('http://backend.test/simulate/refuse_feed'),
      headers: {'Authorization': 'Bearer $token'},
      body: jsonEncode({'handshakes': 1}),
    );
    final stale = token;
    final rejected = <String?>[];
    final feed = follow(
      renew: (old) async {
        rejected.add(old);
        token = await login('alice');
        return true;
      },
    );
    final states = <WakeLinkState>[];
    feed.link.addListener(() {
      final state = feed.link.value.state;
      if (states.isEmpty || states.last != state) states.add(state);
    });

    await feed.setEnabled(enabled: true);
    await until(() => feed.link.value.state == WakeLinkState.connected);

    expect(rejected, [stale]);
    expect(
      states,
      containsAllInOrder([WakeLinkState.unauthorized, WakeLinkState.connected]),
    );
    expect(
      lines(),
      contains(
        'Live updates (socket.io): the sign-in expired — signing in again',
      ),
    );
    expect(server.feed.clientCountOf('alice'), 1);
  });

  test('the airplane switch: off, the connection is dropped and no '
      'handshake starts — no address, no token; on, the next try connects '
      'and catches up', () async {
    final feed = follow();
    await feed.setEnabled(enabled: true);
    await until(() => caughtUp.length == 1);
    final upgrades = server.upgrades;

    network.online = false;
    // What the session's sync does when the switch goes off.
    feed.dropConnection();
    await until(() => server.feed.clientCountOf('alice') == 0);
    await until(() => feed.link.value.state == WakeLinkState.reconnecting);
    // Its tries meanwhile — from 200 ms, doubling — get no socket.
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(server.upgrades, upgrades);
    expect(feed.link.value.reason, contains('switched off in the Sync lab'));

    network.online = true;
    await until(() => feed.link.value.state == WakeLinkState.connected);
    await until(() => caughtUp.length == 2);
    expect(server.upgrades, upgrades + 1);
  });

  test('switched off, it lets go of the socket and says so; on again, it '
      'connects again', () async {
    final feed = follow();
    await feed.setEnabled(enabled: true);
    await until(() => server.feed.clientCountOf('alice') == 1);

    await feed.setEnabled(enabled: false);
    await until(() => server.feed.clientCountOf('alice') == 0);
    expect(feed.link.value.state, WakeLinkState.off);
    expect(lines(), contains('Live updates (socket.io) switched off'));

    await feed.setEnabled(enabled: true);
    await until(() => server.feed.clientCountOf('alice') == 1);
  });
}
