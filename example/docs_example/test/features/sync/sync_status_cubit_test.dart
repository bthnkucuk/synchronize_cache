import 'package:docs_example/features/sync/cubit/sync_status_cubit.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

/// The app bar's one word on sync, from the engine's runs, the live feed
/// and the outbox.
void main() {
  late StreamController<SyncEvent> events;
  late ValueNotifier<WakeLinkStatus> link;
  late StreamController<int> queued;
  late SyncStatusCubit status;

  setUp(() {
    events = StreamController.broadcast(sync: true);
    link = ValueNotifier(WakeLinkStatus.off);
    queued = StreamController(sync: true);
    status = SyncStatusCubit(
      events: events.stream,
      link: link,
      queued: queued.stream,
      sync: () async => const SyncStats(pushed: 2, pulled: 1),
    );
  });

  tearDown(() async {
    await status.close();
    await events.close();
    await queued.close();
    link.dispose();
  });

  test('with nothing going on and the live feed off, it is Online', () {
    expect(status.value.health, SyncHealth.online);
    expect(status.value.label, 'Online');
    expect(status.value.detail, contains('Live updates are off'));
  });

  test('a run says Syncing whatever the feed says, and counts the '
      'queue', () {
    link.value = const WakeLinkStatus(
      WakeLinkState.reconnecting,
      retryIn: Duration(seconds: 4),
    );
    expect(status.value.health, SyncHealth.offline);
    expect(
      status.value.detail,
      'No connection to the server — trying '
      'again in 4 s',
    );

    queued.add(3);
    events.add(const SyncStarted(SyncPhase.push));
    expect(status.value.label, 'Syncing · 3 queued');
  });

  test('a run that found no connection says Offline until one gets '
      'through', () {
    events
      ..add(const SyncStarted(SyncPhase.push))
      ..add(SyncErrorEvent(SyncPhase.push, const NetworkException('down')));
    expect(status.value.health, SyncHealth.offline);
    expect(status.value.detail, 'No connection to the server');

    events
      ..add(const SyncStarted(SyncPhase.push))
      ..add(SyncCompleted(const Duration(milliseconds: 5), DateTime(2026)));
    expect(status.value.health, SyncHealth.online);
  });

  test('a run the server refused says Error, and why', () {
    events.add(
      SyncErrorEvent(
        SyncPhase.pull,
        const TransportException('boom', statusCode: 500),
      ),
    );
    expect(status.value.health, SyncHealth.error);
    expect(
      status.value.detail,
      'The last sync failed: The server is having trouble (HTTP 500)',
    );
  });

  test('the live feed: refused is an Error, connected is Online', () {
    link.value = const WakeLinkStatus(WakeLinkState.unauthorized);
    expect(status.value.health, SyncHealth.error);

    link.value = const WakeLinkStatus(WakeLinkState.connected);
    expect(status.value.health, SyncHealth.online);
    expect(status.value.detail, contains('Live updates on'));
  });
}
