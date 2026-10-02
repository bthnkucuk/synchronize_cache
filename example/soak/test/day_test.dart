import 'package:soak/src/day/day_run.dart';
import 'package:soak/src/orchestrator/report.dart';
import 'package:soak/src/orchestrator/scenarios/day.dart';
import 'package:test/test.dart';

void main() {
  // `soak day` drives 8 days with a sync every 5 minutes; this is the same
  // run, scaled down to stay under a second: a sync every 6 hours, a write
  // every 2, tokens that last 12.
  test(
    'eight days on a fake clock: every schedule on time, nothing piles up',
    () {
      final result = runDay(
        const DayPlan(
          autoSync: Duration(hours: 6),
          writeEvery: Duration(hours: 2),
          throttleFrom: Duration(hours: 4),
          tokenLifetime: Duration(hours: 12),
        ),
      );
      final report = SoakReport(
        scenario: 'day',
        parameters: const {},
        startedAt: DateTime.utc(2026, 10, 2),
      );
      judgeDay(report, result);
      for (final verdict in report.verdicts) {
        expect(
          verdict.passed,
          isTrue,
          reason: '${verdict.check}: ${verdict.evidence}',
        );
      }
      expect(result.runs['auto'], 32);
      expect(result.fullResyncs, [0, 7 * 24 * 3600]);
      // The write of hour 2 meets the outage; it is retried on the backoff,
      // and the retries stop once it is through.
      expect(result.runTimes['retry'], isNotEmpty);
      // The write of hour 4 meets the 429: it waits for the timer's next
      // run, two hours later, not for the retry a day later.
      expect(result.throttledWriteDelay, 2 * 3600);
      expect(result.pendingAtEnd, 0);
      expect(result.serverRows, result.written);
    },
  );
}
