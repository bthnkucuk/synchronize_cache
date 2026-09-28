import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/cubit/sync_status_cubit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

/// A session's sync service, as far as the status reads it: what it says
/// about the runs.
final class _Service extends CubitSignal<SyncServiceState> {
  new() : super(initialState: const SyncServiceState());

  void say(SyncServiceState state) => emit(state);
}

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

  test('with the session\'s service, Syncing lasts while the service counts '
      'a run — one kind\'s run ending does not end it', () async {
    final service = _Service();
    final withService = SyncStatusCubit(
      events: events.stream,
      link: link,
      queued: const Stream.empty(),
      sync: () async => const SyncStats(),
      service: service,
    );
    addTearDown(service.close);
    addTearDown(withService.close);

    events.add(const SyncStarted(SyncPhase.push));
    expect(
      withService.value.health,
      SyncHealth.online,
      reason: 'the service has not counted a run',
    );

    service.say(const SyncServiceState(activity: SyncActivity.syncing));
    expect(withService.value.health, SyncHealth.syncing);
    // The todos' run is done; the notes' is not.
    events.add(SyncCompleted(const Duration(milliseconds: 5), DateTime(2026)));
    expect(withService.value.health, SyncHealth.syncing);

    service.say(const SyncServiceState());
    expect(withService.value.health, SyncHealth.online);
  });

  // App review 2026-09-28 #9: a run that waited for the user's answer said
  // "Syncing" for as long as nobody answered.
  test('a run that waits for the user\'s decision says so, and is not '
      'Syncing', () async {
    final service = _Service();
    final withService = SyncStatusCubit(
      events: events.stream,
      link: link,
      queued: const Stream.empty(),
      sync: () async => const SyncStats(),
      service: service,
    );
    addTearDown(service.close);
    addTearDown(withService.close);

    service.say(const SyncServiceState(activity: SyncActivity.waiting));

    expect(withService.value.health, SyncHealth.decision);
    expect(withService.value.label, 'Needs you');
    expect(
      withService.value.detail,
      'A todo changed here and on another device: the sync waits for your '
      'decision',
    );

    service.say(const SyncServiceState(activity: SyncActivity.syncing));
    expect(withService.value.health, SyncHealth.syncing);
  });
}
