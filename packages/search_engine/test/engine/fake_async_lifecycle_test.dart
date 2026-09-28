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
}
