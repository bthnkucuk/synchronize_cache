import 'dart:async';

import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/cubit/sync_run_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The session's sync has two engines (case L6): its own, and the one of
/// the kinds woken over socket.io — the readings — whose runs it tells
/// under ids below zero (`SyncService.wakeRunId`). The sync log groups the
/// runs one engine starts together; a run of the other engine that starts
/// in the same turn, with the same trigger, is a run of its own.
void main() {
  test(
    'a /ws live update of the todos and a socket.io one of the readings, '
    'started in the same turn, are two runs, each named for its call',
    () async {
      final events = StreamController<SyncEvent>.broadcast();
      final calls = StreamController<SyncCallNote>.broadcast(sync: true);
      final log = SyncRunLog(device: 'A')
        ..follow(events.stream)
        ..followCalls(calls.stream);
      addTearDown(() async {
        await log.close();
        await events.close();
        await calls.close();
      });

      calls
        ..add(
          const SyncCallNote(
            id: 1,
            what: SyncService.liveUpdateRun,
            trigger: SyncTrigger.wake,
            kinds: {'todos'},
          ),
        )
        ..add(
          const SyncCallNote(
            id: 2,
            what: SyncService.socketIoUpdateRun,
            trigger: SyncTrigger.wake,
            kinds: {'readings'},
          ),
        );
      final readingsRun = SyncService.wakeRunId(0);
      events
        ..add(
          const SyncRunStarted(
            runId: 0,
            kinds: {'todos'},
            push: false,
            pull: true,
            trigger: SyncTrigger.wake,
          ),
        )
        ..add(
          SyncRunStarted(
            runId: readingsRun,
            kinds: const {'readings'},
            push: false,
            pull: true,
            trigger: SyncTrigger.wake,
          ),
        );
      await Future<void>.delayed(Duration.zero);
      final at = DateTime.utc(2026, 10);
      events
        ..add(
          SyncCompleted(
            Duration.zero,
            at,
            stats: const SyncStats(pulled: 1),
            runId: 0,
          ),
        )
        ..add(
          SyncCompleted(
            Duration.zero,
            at,
            stats: const SyncStats(pulled: 1),
            runId: readingsRun,
          ),
        );
      await Future<void>.delayed(Duration.zero);
      log.flush();

      expect(
        {for (final run in log.value.runs) run.what: run.kinds},
        {
          SyncService.liveUpdateRun: {'todos'},
          SyncService.socketIoUpdateRun: {'readings'},
        },
      );
      expect(log.value.runs.every((run) => !run.running), isTrue);
    },
  );
}
