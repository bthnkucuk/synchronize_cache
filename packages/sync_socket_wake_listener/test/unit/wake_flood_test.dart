// A feed that wakes far more often than any app writes — a server stuck in a
// loop, a hostile one — the security pass of 2026-10-02. What the listener
// keeps of the wakes while a run is going must not grow with them.
@TestOn('vm')
library;

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../support/fake_wake_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a hundred thousand wakes of one kind during a run: the next run is '
      'handed a bounded burst, and it does not pass for this device\'s own '
      'write', () {
    fakeAsync((async) {
      final channel = FakeWakeChannel();
      final events = <WakeEvent>[];
      final listener = SocketWakeListener<SyncDatabaseMixin>.channel(
        channel: channel,
        catchUp: () async {},
        onWakeEvent: (event) async {
          events.add(event);
          // A run that takes a while: the wakes pile up behind it.
          await Future<void>.delayed(const Duration(seconds: 5));
        },
      );
      unawaited(listener.start());
      async.flushMicrotasks();
      channel.accept();
      async.elapse(const Duration(seconds: 1));

      channel.wake('todos', device: 'A');
      async.elapse(const Duration(seconds: 1));
      expect(events, hasLength(1), reason: 'the first run is going');
      for (var i = 0; i < 100000; i++) {
        channel.wake('todos', device: 'A');
      }
      async.elapse(const Duration(seconds: 10));

      expect(events, hasLength(2));
      expect(events.last.messages.length, lessThanOrEqualTo(1001));
      expect(
        events.last.onlyFrom('A'),
        isFalse,
        reason: 'what was not kept may have been anybody\'s',
      );
      unawaited(listener.dispose());
      async.flushMicrotasks();
    });
  });

  test('ten thousand kinds at once: a bounded number of runs — one catch-up '
      'of everything', () {
    fakeAsync((async) {
      final channel = FakeWakeChannel();
      final woken = <String>[];
      var catchUps = 0;
      final listener = SocketWakeListener<SyncDatabaseMixin>.channel(
        channel: channel,
        catchUp: () async => catchUps++,
        onWakeEvent: (event) async => woken.add(event.kind),
      );
      unawaited(listener.start());
      async.flushMicrotasks();
      channel.accept();
      async.elapse(const Duration(seconds: 1));
      expect(catchUps, 1, reason: 'the catch-up after connecting');

      for (var i = 0; i < 10000; i++) {
        channel.wake('kind-$i');
      }
      async.elapse(const Duration(seconds: 2));

      expect(woken.length, lessThanOrEqualTo(256));
      expect(catchUps, 2);
      unawaited(listener.dispose());
      async.flushMicrotasks();
    });
  });
}
