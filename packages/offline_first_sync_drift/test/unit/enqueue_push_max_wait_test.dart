// The longest wait of push-on-change (`SyncConfig.enqueuePushMaxWait`,
// edge-cases round SP6): the debounce restarts at every write, so writes that
// keep coming less than a debounce apart held the push back for as long as
// they came. On a fake clock, at the scheduler: when it asks for a push. The
// engine-level side, in real time, is SP6/maxWait in `edge_cases_test.dart`.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift/src/internal/enqueue_push_scheduler.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

const _kind = 'k';

/// The times, from the first write, at which the scheduler asked for a push
/// while [writes] ran on a fake clock with [config], and the longest a write
/// waited for the push after it.
({List<int> pushes, int longestWait}) _run(
  SyncConfig config,
  void Function(FakeAsync async, void Function() write) writes, {
  void Function(EnqueuePushScheduler scheduler)? meanwhile,
}) {
  final pushes = <int>[];
  final unpushed = <int>[];
  var longestWait = 0;
  fakeAsync((async) {
    final db = TestDatabase();
    final scheduler = EnqueuePushScheduler(
      db: db,
      config: config,
      push: (kind) {
        final now = async.elapsed.inMilliseconds;
        pushes.add(now);
        for (final at in unpushed) {
          if (now - at > longestWait) longestWait = now - at;
        }
        unpushed.clear();
      },
      kinds: const {_kind},
    )..attach();
    writes(async, () {
      unpushed.add(async.elapsed.inMilliseconds);
      db.notifyOutboxCommitted(_kind);
    });
    meanwhile?.call(scheduler);
    async.elapse(const Duration(seconds: 5));
    scheduler.dispose();
    db.close();
    async.flushMicrotasks();
  });
  return (pushes: pushes, longestWait: longestWait);
}

/// A write every 2 ms for 2 s.
void _burst(FakeAsync async, void Function() write) {
  for (var at = 0; at < 2000; at += 2) {
    write();
    async.elapse(const Duration(milliseconds: 2));
  }
}

void main() {
  test('without a max wait, a burst of writes 2 ms apart for 2 s is one '
      'push, a debounce after its last write', () {
    final run = _run(const SyncConfig(pushOnEnqueue: true), _burst);

    expect(run.pushes, [1998 + 250]);
    expect(run.longestWait, 2248);
  });

  test('with a max wait of 500 ms the same burst is pushed every 500 ms, and '
      'no write waits longer', () {
    final run = _run(
      const SyncConfig(
        pushOnEnqueue: true,
        enqueuePushMaxWait: Duration(milliseconds: 500),
      ),
      _burst,
    );

    expect(run.pushes, [500, 1000, 1500, 2000]);
    expect(run.longestWait, lessThanOrEqualTo(500));
  });

  test(
    'writes further apart than the debounce are pushed by it, as before',
    () {
      final run = _run(
        const SyncConfig(
          pushOnEnqueue: true,
          enqueuePushMaxWait: Duration(milliseconds: 500),
        ),
        (async, write) {
          for (var i = 0; i < 3; i++) {
            write();
            async.elapse(const Duration(milliseconds: 400));
          }
        },
      );

      expect(run.pushes, [250, 650, 1050]);
    },
  );

  test('a max wait shorter than the debounce pushes that long after the '
      'first write', () {
    final run = _run(
      const SyncConfig(
        pushOnEnqueue: true,
        enqueuePushMaxWait: Duration(milliseconds: 100),
      ),
      (async, write) => write(),
    );

    expect(run.pushes, [100]);
  });

  test('turned off, the deadline of a burst goes with the debounce', () {
    final run = _run(
      const SyncConfig(
        pushOnEnqueue: true,
        enqueuePushMaxWait: Duration(milliseconds: 500),
      ),
      (async, write) {
        write();
        async.elapse(const Duration(milliseconds: 100));
      },
      meanwhile: (scheduler) => scheduler.enabled = false,
    );

    expect(run.pushes, isEmpty);
  });

  test('allocates 1 timer per burst when enqueuePushMaxWait <= enqueuePushDebounce', () {
    fakeAsync((async) {
      var timersCreated = 0;
      runZoned(
        () {
          final db = TestDatabase();
          final scheduler = EnqueuePushScheduler(
            db: db,
            config: const SyncConfig(
              pushOnEnqueue: true,
              enqueuePushDebounce: Duration(milliseconds: 250),
              enqueuePushMaxWait: Duration(milliseconds: 100),
            ),
            push: (_) {},
            kinds: const {_kind},
          )..attach();
          try {
            for (var i = 0; i < 10; i++) {
              db.notifyOutboxCommitted(_kind);
              async.elapse(const Duration(milliseconds: 5));
            }
            expect(timersCreated, 1);
          } finally {
            scheduler.dispose();
            unawaited(db.close());
            async.flushMicrotasks();
          }
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, f) {
            timersCreated++;
            return parent.createTimer(zone, duration, f);
          },
        ),
      );
    });
  });
}
