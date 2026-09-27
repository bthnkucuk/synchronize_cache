import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/services/conflict_handler.dart';
import 'package:todo_advanced_frontend/services/live_updates.dart';
import 'package:todo_advanced_frontend/services/network_switch.dart';
import 'package:todo_advanced_frontend/services/sync_service.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';

import '../helpers/fake_backend.dart';
import '../helpers/fake_feed_channel.dart';

/// The lab's "no connection" switch and the live feed: the feed's socket is
/// this device's too, so it goes down with the switch — "reconnecting…", as
/// on a device that lost its network — and comes back when it is on again.
void main() {
  // The feed follows the app lifecycle.
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late NetworkSwitch network;
  late List<FakeFeedChannel> sockets;
  late SyncService sync;

  setUp(() async {
    final backend = FakeBackend();
    db = AppDatabase(NativeDatabase.memory());
    network = NetworkSwitch();
    sockets = [];
    sync = SyncService(
      db: db,
      baseUrl: 'http://backend.test',
      conflictHandler: ConflictHandler(),
      todoSync: todoSyncTable(db),
      client: backend.client,
      networkSwitch: network,
      connectLiveFeed: (_) {
        final socket = FakeFeedChannel();
        sockets.add(socket);
        socket.emit(jsonEncode({'type': 'hello', 'clients': 1}));
        return socket;
      },
    );
    await sync.start();
    await _until(() => sync.live.state == LiveUpdatesState.connected);
  });

  tearDown(() async {
    await sync.close();
    await db.close();
  });

  test('switching the connection off drops the live feed, and no socket '
      'opens until it is on again', () async {
    network.online = false;

    expect(sockets.single.closed, isTrue);
    await _until(() => sync.live.state == LiveUpdatesState.reconnecting);
    // Past the first retry: it failed without a socket.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(sockets, hasLength(1));
    expect(sync.live.state, LiveUpdatesState.reconnecting);

    network.online = true;
    await _until(() => sync.live.state == LiveUpdatesState.connected);
    expect(sockets, hasLength(2));
  });
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('timed out waiting for a condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
