// Starting and stopping must complete on a fake clock. `stop()` used to
// await the cancel of drift's `tableUpdates` subscription, which completes
// in the root zone — never run in a fake-async test — so a sign-out in an
// app's widget test hung until the test stepped out into real time.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

void main() {
  /// Whether [step] completes within [within] of fake time, after the engine
  /// was started for `u1`.
  bool completesOnAFakeClock(
    Future<void> Function(SearchEngine<TestDatabase> engine) step, {
    Duration within = const Duration(seconds: 5),
  }) {
    var started = false;
    var completed = false;
    fakeAsync((async) {
      final db = TestDatabase();
      final engine = SearchEngine(db: db, tables: allTables(db), config: quiet);
      unawaited(engine.start(userId: 'u1').then((_) => started = true));
      async.elapse(within);
      if (started) {
        unawaited(
          step(engine).then(
            (_) => completed = true,
            onError: (Object _) => completed = true,
          ),
        );
        async.elapse(within);
      }
      engine.dispose();
      unawaited(db.close());
      async.flushMicrotasks();
    });
    expect(started, isTrue, reason: 'start() completes on a fake clock');
    return completed;
  }

  test('stop() completes', () {
    expect(completesOnAFakeClock((engine) => engine.stop()), isTrue);
  });

  test('start() for another user completes', () {
    expect(
      completesOnAFakeClock((engine) => engine.start(userId: 'u2')),
      isTrue,
    );
  });

  test('clear() of the signed-in user completes', () {
    expect(
      completesOnAFakeClock((engine) => engine.clear(userId: 'u1')),
      isTrue,
    );
  });

  group('wake-up timer hygiene', () {
    const armed = SearchConfig(
      indexDebounce: Duration(seconds: 30),
      backoffMin: Duration(minutes: 5),
      backoffMax: Duration(minutes: 10),
    );

    void withFakeEngine({
      List<SearchSource> Function(TestDatabase db)? tables,
      TestClock? clock,
      bool start = true,
      required void Function(
        FakeAsync async,
        TestDatabase db,
        SearchEngine<TestDatabase> search,
      )
      body,
    }) {
      fakeAsync((async) {
        final db = TestDatabase();
        final search = SearchEngine(
          db: db,
          tables: tables?.call(db) ?? [db.notes],
          config: armed,
          clock: clock?.now,
        );
        try {
          if (start) {
            unawaited(search.start(userId: 'u1'));
            async.elapse(const Duration(seconds: 31));
            expect(async.pendingTimers, isEmpty);
          }
          body(async, db, search);
        } finally {
          search.dispose();
          unawaited(db.close());
          async.flushMicrotasks();
        }
      });
    }

    test('stale backoff timer is cancelled once the queue drains empty', () {
      final clock = TestClock();
      var allowContent = false;
      withFakeEngine(
        clock: clock,
        tables: (db) => [
          notesWithContent(
            db,
            content: (note) async => allowContent
                ? 'resolved transcript'
                : throw const SearchRetryLater('offline'),
          ),
        ],
        body: (async, db, search) {
          unawaited(putNote(db, id: 'n1', title: 'interview'));
          async.flushMicrotasks();

          var pass1Done = false;
          unawaited(search.indexNow().then((_) => pass1Done = true));
          async.elapse(const Duration(seconds: 35));
          expect(pass1Done, isTrue);
          expect(async.pendingTimers, hasLength(1));

          allowContent = true;
          clock.advance(const Duration(minutes: 6));
          var pass2Done = false;
          unawaited(search.indexNow().then((_) => pass2Done = true));
          async.elapse(const Duration(milliseconds: 1));
          expect(pass2Done, isTrue);
          expect(async.pendingTimers, isEmpty);
        },
      );
    });

    test('stale debounce timer is cancelled when indexNow() drains', () {
      withFakeEngine(
        body: (async, db, search) {
          unawaited(putNote(db, id: 'n1', title: 'fresh note'));
          async.flushMicrotasks();
          expect(async.pendingTimers, hasLength(1));

          var done = false;
          unawaited(search.indexNow().then((_) => done = true));
          async.elapse(const Duration(milliseconds: 1));
          expect(done, isTrue);
          expect(async.pendingTimers, isEmpty);
        },
      );
    });

    test(
      'writes while paused allocate 0 wake-up timers and leave 0 pending',
      () {
        fakeAsync((async) {
          var timersCreated = 0;
          runZoned(
            () {
              final db = TestDatabase();
              final search = SearchEngine(
                db: db,
                tables: [db.notes],
                config: armed,
              );
              try {
                unawaited(search.start(userId: 'u1'));
                async.elapse(const Duration(seconds: 31));
                expect(async.pendingTimers, isEmpty);

                search.pause();
                timersCreated = 0;

                for (var i = 0; i < 10; i++) {
                  unawaited(putNote(db, id: 'p$i', title: 'paused $i'));
                }
                async.flushMicrotasks();

                expect(timersCreated, isZero);
                expect(async.pendingTimers, isEmpty);
              } finally {
                search.dispose();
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
      },
    );

    test('resume() while stopped arms 0 timers', () {
      withFakeEngine(
        start: false,
        body: (async, db, search) {
          search
            ..pause()
            ..resume();
          async.flushMicrotasks();

          expect(async.pendingTimers, isEmpty);
        },
      );
    });
  });
}
