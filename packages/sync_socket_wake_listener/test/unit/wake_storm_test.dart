// SP7, review round 2026-10-02 (the catalogue and its findings:
// .claude/reviews/2026-10-02/edge_cases.md): a feed that wakes the same kind
// every 100 ms for a minute — a bulk import on another device, a server
// stuck in a loop. The kind's runs stay one at a time and no more than the
// debounce window allows, and the last wake is answered. On a fake clock,
// against a channel the test drives by hand; what the test measured is in
// the reasons of its expectations, and printed.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:math' show max;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncDatabaseMixin;
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

import '../support/fake_wake_channel.dart';

/// What a test measured, in its output as well as in its reasons.
// ignore: avoid_print
void _report(String line) => print(line);

/// A run of the woken kind: when it started and ended, and the numbers of
/// the wakes it was handed.
typedef _Run = ({Duration start, Duration end, List<int> wakes});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SP7 a wake every 100 ms for a minute: one run of the kind at a time, '
      'no more runs than the debounce window allows, and the last wake is '
      'answered by a run that starts after it', () {
    fakeAsync((async) {
      const debounce = Duration(milliseconds: 300);
      const runTakes = Duration(milliseconds: 150);
      const every = Duration(milliseconds: 100);
      const storm = Duration(minutes: 1);

      final channel = FakeWakeChannel();
      final errors = <Object>[];
      final runs = <_Run>[];
      var running = 0;
      var mostAtOnce = 0;
      final listener = SocketWakeListener<SyncDatabaseMixin>.channel(
        channel: channel,
        debounce: debounce,
        catchUp: () async {},
        onWakeEvent: (event) async {
          running++;
          mostAtOnce = max(mostAtOnce, running);
          final start = async.elapsed;
          await Future<void>.delayed(runTakes);
          running--;
          runs.add((
            start: start,
            end: async.elapsed,
            wakes: [
              for (final message in event.messages) int.parse(message.id!),
            ],
          ));
        },
        randomizationFactor: 0,
        onError: (error, _, [_]) => errors.add(error),
      );
      unawaited(listener.start());
      async.flushMicrotasks();
      channel.accept();
      // The catch-up after the connect.
      async.elapse(debounce);

      // When each wake arrived; a wake's number is its index.
      final wokenAt = <Duration>[];
      final stormStart = async.elapsed;
      while (async.elapsed - stormStart < storm) {
        wokenAt.add(async.elapsed);
        channel.wake('todos', id: '${wokenAt.length - 1}');
        async.elapse(every);
      }
      async.elapse(const Duration(seconds: 2));

      int ms(Duration at) => (at - stormStart).inMilliseconds;
      // Which run answered each wake, and how long the wake waited for it.
      final answeredBy = <int, _Run>{};
      final answeredTwice = <int>[];
      var longestWait = Duration.zero;
      var longestWaitOf = -1;
      for (final run in runs) {
        for (final wake in run.wakes) {
          if (answeredBy.containsKey(wake)) answeredTwice.add(wake);
          answeredBy[wake] = run;
          final wait = run.start - wokenAt[wake];
          if (wait > longestWait) {
            longestWait = wait;
            longestWaitOf = wake;
          }
        }
      }
      final unanswered = [
        for (var wake = 0; wake < wokenAt.length; wake++)
          if (!answeredBy.containsKey(wake)) wake,
      ];
      final overlapping = [
        for (var i = 1; i < runs.length; i++)
          if (runs[i].start < runs[i - 1].end) i,
      ];
      var shortestPeriod = storm;
      var longestPeriod = Duration.zero;
      for (var i = 1; i < runs.length; i++) {
        final period = runs[i].start - runs[i - 1].start;
        shortestPeriod = period < shortestPeriod ? period : shortestPeriod;
        longestPeriod = period > longestPeriod ? period : longestPeriod;
      }
      final last = wokenAt.length - 1;
      final lastRun = answeredBy[last];
      final lower =
          storm.inMilliseconds ~/ (debounce + runTakes + every).inMilliseconds -
          2;
      final upper = storm.inMilliseconds ~/ debounce.inMilliseconds + 2;
      final unansweredShown = unanswered.length <= 10
          ? '$unanswered'
          : '${unanswered.sublist(0, 10)} and ${unanswered.length - 10} more';
      final lastRunSpan = lastRun == null
          ? 'none'
          : '${ms(lastRun.start)}..${ms(lastRun.end)} ms';

      final evidence =
          '${wokenAt.length} wakes of todos ${every.inMilliseconds} ms apart '
          'over ${storm.inSeconds} s, debounce ${debounce.inMilliseconds} ms, '
          'a run takes ${runTakes.inMilliseconds} ms: ${runs.length} runs '
          '(bounds $lower..$upper), at most $mostAtOnce at once, '
          'overlapping runs $overlapping, a run started every '
          '${shortestPeriod.inMilliseconds}..${longestPeriod.inMilliseconds} '
          'ms, the first at ${runs.isEmpty ? '-' : ms(runs.first.start)} ms '
          'handed ${runs.isEmpty ? '-' : runs.first.wakes.length} wakes; '
          'longest wait from a wake to the start of the run that answered it: '
          '${longestWait.inMilliseconds} ms (wake #$longestWaitOf at '
          '${longestWaitOf < 0 ? '-' : ms(wokenAt[longestWaitOf])} ms); wakes '
          'answered by no run: $unansweredShown, by two: $answeredTwice; the '
          'last wake (#$last at ${ms(wokenAt[last])} ms) answered by the run '
          'of $lastRunSpan; errors: $errors';
      _report('SP7: $evidence');

      expect(mostAtOnce, 1, reason: evidence);
      expect(overlapping, isEmpty, reason: evidence);
      expect(runs.length, inInclusiveRange(lower, upper), reason: evidence);
      expect(unanswered, isEmpty, reason: evidence);
      expect(answeredTwice, isEmpty, reason: evidence);
      expect(lastRun, isNotNull, reason: evidence);
      expect(
        lastRun!.start,
        greaterThanOrEqualTo(wokenAt[last]),
        reason: evidence,
      );
      expect(errors, isEmpty, reason: evidence);

      unawaited(listener.dispose());
      async.flushMicrotasks();
    });
  });
}
