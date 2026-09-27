import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:docs_example/features/sync/data/switchable_client.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../helpers/fake_backend.dart';
import '../../helpers/fake_feed_channel.dart';
import '../../helpers/sync_harness.dart';
import '../../helpers/test_database.dart';

/// The Sync lab's "no connection" switch: every request of the device goes
/// through it — the live feed's socket too, which goes down with it,
/// "reconnecting…" as on a device that lost its network, and comes back
/// when it is on again.
void main() {
  // The feed follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeBackend backend;
  late AppDatabase db;
  late NetworkSwitch network;
  late List<FakeFeedChannel> sockets;
  late TestSync harness;

  setUp(() async {
    backend = FakeBackend();
    db = createTestDatabase();
    network = NetworkSwitch();
    sockets = [];
    harness = TestSync(
      db,
      backend,
      authorization: await signIn(backend, 'alice'),
      network: network,
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        socket.emit(jsonEncode({'type': 'hello', 'clients': 1}));
        return socket;
      },
    );
    await harness.sync.start();
    await until(
      () => harness.sync.live.value.state == LiveUpdatesState.connected,
    );
  });

  tearDown(() async {
    await harness.close();
    await network.close();
    await db.close();
  });

  test('a request fails the way a missing network does, and goes out again '
      'once it is on', () async {
    final client = SwitchableClient(network, inner: backend.client);
    final health = Uri.parse('http://backend.test/health');

    network.online = false;
    await expectLater(client.get(health), throwsA(isA<http.ClientException>()));

    network.online = true;
    expect((await client.get(health)).statusCode, 200);
  });

  test('switching the connection off drops the live feed, and no socket '
      'opens until it is on again', () async {
    network.online = false;

    expect(sockets.single.closed, isTrue);
    await until(
      () => harness.sync.live.value.state == LiveUpdatesState.reconnecting,
    );
    // Past the first retry: it failed without a socket.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(sockets, hasLength(1));
    expect(harness.sync.live.value.state, LiveUpdatesState.reconnecting);

    network.online = true;
    await until(
      () => harness.sync.live.value.state == LiveUpdatesState.connected,
      timeout: const Duration(seconds: 10),
    );
    expect(sockets, hasLength(2));
  });

  test('a sync without a network fails as offline, and the change waits '
      'without spending an attempt', () async {
    await TodoRepository(
      db,
      harness.sync.todoTable,
      userId: 'alice',
    ).create(title: 'Written offline');
    backend.requests.clear();
    network.online = false;

    await expectLater(harness.sync.sync(), throwsA(anything));

    expect(backend.requests, isEmpty);
    final queued = await db.select(db.syncOutbox).getSingle();
    expect(queued.tryCount, 0);
  });
}
