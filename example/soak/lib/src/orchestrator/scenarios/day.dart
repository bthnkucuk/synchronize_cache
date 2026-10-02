import 'package:soak/src/day/day_run.dart';
import 'package:soak/src/orchestrator/report.dart';
import 'package:soak/src/orchestrator/run_context.dart';

/// `day`: [SoakOptions.days] days of a device on a fake clock (no backend,
/// no device process): the automatic sync every 5 minutes, a write every 10,
/// an hour of outage, ten minutes of `429` with `Retry-After: 86400`, tokens
/// that last an hour, a full resync due every 7 days.
Future<void> runDayScenario(RunContext run) async {
  final plan = DayPlan(days: run.options.days);
  run.log('Driving ${plan.days} days on a fake clock …');
  run.clock.start();
  final result = runDay(plan);
  run.report.extra['day'] = result.toJson();
  judgeDay(run.report, result);
  run.report.took = run.clock.elapsed;
  await run.report.write(run.reportDir);
  run.log('Report: ${run.reportDir}/summary.md');
}

/// The verdicts of a day: every schedule fired as often as it should, none
/// twice, none never, and nothing accumulated.
void judgeDay(SoakReport report, DayResult result) {
  final plan = result.plan;
  final total = Duration(days: plan.days);
  final expectedAuto = total.inMinutes ~/ plan.autoSync.inMinutes;
  final auto = result.runs['auto'] ?? 0;
  report.verdicts.add(
    Verdict(
      check: 'day: the automatic sync fires on time, no more, no less',
      passed: (auto - expectedAuto).abs() <= 1,
      evidence:
          '$auto runs by the timer in ${plan.days} days, '
          '$expectedAuto expected (every ${plan.autoSync.inMinutes} min)',
    ),
  );
  final expectedResyncs =
      1 + total.inMinutes ~/ plan.fullResyncInterval.inMinutes;
  final resyncHours = [for (final t in result.fullResyncs) t / 3600];
  report.verdicts.add(
    Verdict(
      check: 'day: a full resync when due, once',
      passed: result.fullResyncs.length == expectedResyncs,
      evidence:
          '${result.fullResyncs.length} full resyncs at hours '
          '${resyncHours.map((h) => h.toStringAsFixed(2)).toList()}; '
          '$expectedResyncs expected (the first sync, then every '
          '${plan.fullResyncInterval.inDays} days)',
    ),
  );
  final retries = (result.runTimes['retry'] ?? const <double>[]);
  final outageFrom = plan.outageFrom.inSeconds;
  final outageTo = outageFrom + plan.outageLength.inSeconds;
  final duringOutage = retries
      .where((t) => t >= outageFrom && t < outageTo + 130)
      .length;
  final throttleFrom = plan.throttleFrom.inSeconds;
  final duringRetryAfter = retries
      .where(
        (t) =>
            t > throttleFrom + 1 &&
            t < throttleFrom + plan.retryAfter.inSeconds,
      )
      .length;
  final elsewhere = retries.length - duringOutage;
  // A retry waits backoffMin, then twice as long, up to backoffMax: an hour
  // of outage holds the doublings up to the cap and then one every cap.
  final bound = 10 + plan.outageLength.inSeconds ~/ plan.backoffMax.inSeconds;
  report.verdicts.add(
    Verdict(
      check: 'day: retries bounded during an outage',
      passed: duringOutage <= bound,
      evidence:
          '$duringOutage retry runs in the hour of outage (and the '
          'two minutes after it); at most $bound expected from a backoff of '
          '${plan.backoffMin.inSeconds} s doubling to '
          '${plan.backoffMax.inSeconds} s; ${retries.length} retry runs in '
          'all, at seconds ${retries.take(8).map((t) => t.round()).toList()}…',
    ),
  );
  report.verdicts.add(
    Verdict(
      check: 'day: Retry-After of a day is kept',
      passed: duringRetryAfter == 0,
      evidence:
          '$duringRetryAfter retry runs within the day the server asked '
          'for (from ${plan.throttleFrom.inHours} h); the write queued in '
          'the window reached the server '
          '${result.throttledWriteDelay?.toStringAsFixed(0) ?? 'never'} s '
          'later, with the timer\'s next run; retry runs outside the outage: '
          '$elsewhere',
    ),
  );
  final hours = plan.days * 24;
  final expiries = total.inMinutes ~/ plan.tokenLifetime.inMinutes;
  report.verdicts.add(
    Verdict(
      check: 'day: a token renewed once per expiry',
      passed:
          result.renewals <= expiries + 2 && result.renewals >= expiries - 2,
      evidence:
          '${result.renewals} renewals for $expiries expiries in '
          '$hours hours (tokens last ${plan.tokenLifetime.inMinutes} min); '
          '${result.logins} sign-ins in all',
    ),
  );
  report.verdicts.add(
    Verdict(
      check: 'day: timers do not accumulate',
      passed: result.timersMax() <= 8,
      evidence:
          'at most ${result.timersMax()} timers pending at an hour '
          'mark (${result.timers.take(6).map((t) => t.$2).toList()}… '
          '${result.timers.reversed.take(3).map((t) => t.$2).toList()} at the '
          'end)',
    ),
  );
  report.verdicts.add(
    Verdict(
      check: 'day: everything written arrives',
      passed:
          result.pendingAtEnd == 0 &&
          result.serverRows == result.written &&
          result.pushed >= result.written,
      evidence:
          '${result.written} written, ${result.pushed} pushed, '
          '${result.serverRows} on the server, ${result.pendingAtEnd} '
          'queued at the end; errors ${result.errors}; '
          '${result.realTime.inMilliseconds} ms of real time',
    ),
  );
}
