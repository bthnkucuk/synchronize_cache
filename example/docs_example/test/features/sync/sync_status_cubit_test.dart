import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/cubit/sync_status_cubit.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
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

  test('the live feed: refused says the sign-in expired — not an error: '
      'the feed signs in again —, connected is Online', () {
    link.value = const WakeLinkStatus(WakeLinkState.unauthorized);
    expect(status.value.health, SyncHealth.online);
    expect(status.value.detail, contains('the sign-in expired'));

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

  // QA 2026-09-28 F17 / UI-1: with live updates off, the pill said "Online"
  // while the connection was off and every send failed.
  group('the pill over {connection} × {live updates} × {0 / N waiting / '
      'stuck}', () {
    /// The events one state of the world makes: live updates connected,
    /// reconnecting or off; nothing queued, changes sent (or not), or
    /// stuck changes and one more try.
    void world({
      required bool online,
      required bool live,
      required String queue,
    }) {
      link.value = !live
          ? WakeLinkStatus.off
          : online
          ? const WakeLinkStatus(WakeLinkState.connected)
          : const WakeLinkStatus(
              WakeLinkState.reconnecting,
              retryIn: Duration(seconds: 3),
            );
      if (queue == '0') {
        queued.add(0);
        return;
      }
      queued.add(2);
      if (queue == 'stuck') {
        // Stuck: refused by the server until the budget ran out — the
        // item's fault, not the connection's.
        events.add(
          OperationFailedEvent(
            opId: 'op-0',
            kind: 'todos',
            entityId: 'todo-0',
            error: TransportException.httpError(422),
          ),
        );
      }
      events
        ..add(const SyncStarted(SyncPhase.push))
        ..add(
          online
              ? const OperationPushedEvent(
                  opId: 'op-1',
                  kind: 'todos',
                  entityId: 'todo-1',
                  operationType: 'upsert',
                )
              : OperationFailedEvent(
                  opId: 'op-1',
                  kind: 'todos',
                  entityId: 'todo-1',
                  error: const NetworkException('no connection'),
                  willRetry: true,
                ),
        )
        // A push whose change failed ends like any other run.
        ..add(
          SyncCompleted(
            const Duration(milliseconds: 5),
            DateTime(2026),
            stats: SyncStats(pushed: online ? 1 : 0, errors: online ? 0 : 1),
          ),
        );
    }

    for (final online in [true, false]) {
      for (final live in [true, false]) {
        for (final queue in ['0', 'N', 'stuck']) {
          // Offline whenever the last send found no connection, or the
          // socket lost it; with nothing sent and no socket, nothing says so.
          final offline = !online && (live || queue != '0');
          test('connection ${online ? 'on' : 'off'}, live updates '
              '${live ? 'on' : 'off'}, $queue waiting: '
              '${offline ? 'Offline' : 'Online'}', () {
            world(online: online, live: live, queue: queue);
            expect(
              status.value.health,
              offline ? SyncHealth.offline : SyncHealth.online,
              reason: status.value.detail,
            );
          });
        }
      }
    }

    test('a send that gets through again says Online again', () {
      world(online: false, live: false, queue: 'N');
      expect(status.value.health, SyncHealth.offline);
      expect(
        status.value.detail,
        contains('the last send did not get through'),
      );
      world(online: true, live: false, queue: 'N');
      expect(status.value.health, SyncHealth.online);
    });

    // QA round 3's N15: "it is tried again by itself" with automatic sync
    // and "send right after every change" both off — nothing retried, and
    // the pill stayed Offline until Send now.
    test('Offline after a send found no connection says what tries again: '
        'the engine with "send right after" on, else the next automatic '
        'sync, else nothing — Send now; and a send that gets through ends '
        'it', () async {
      final service = _Service();
      final withService = SyncStatusCubit(
        events: events.stream,
        link: link,
        queued: const Stream.empty(),
        sync: () async => const SyncStats(),
        service: service,
      );
      addTearDown(withService.close);
      addTearDown(service.close);
      String detail() => withService.value.detail;

      world(online: false, live: false, queue: 'N');
      expect(withService.value.health, SyncHealth.offline);
      expect(detail(), isNot(contains('by itself')));
      expect(detail(), contains('until you press Send now'));

      service.say(
        const SyncServiceState(
          autoSync: AutoSyncSettings(
            enabled: true,
            interval: Duration(seconds: 30),
          ),
        ),
      );
      expect(detail(), contains('at the next automatic sync'));
      expect(detail(), isNot(contains('until you press Send now')));

      service.say(const SyncServiceState(pushOnChange: true));
      expect(detail(), contains('tries it again by itself'));

      world(online: true, live: false, queue: 'N');
      expect(withService.value.health, SyncHealth.online);
    });

    // QA 2026-09-28 F4: refused, the live feed signs in again; the pill
    // says why other devices' changes wait meanwhile.
    test('the live feed refused (an expired sign-in): Online, and the '
        'tooltip says live updates are off until it signs in again', () {
      link.value = const WakeLinkStatus(
        WakeLinkState.unauthorized,
        reason: 'connection closed (4401 Sign in first)',
      );
      expect(status.value.health, SyncHealth.online);
      expect(status.value.detail, contains('Live updates are off for now'));
      expect(status.value.detail, contains('the sign-in expired'));
    });
  });
}
