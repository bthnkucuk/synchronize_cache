import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:flutter_test/flutter_test.dart';

/// The probes that fail against the current packages — engine findings, not
/// failures of the probes — with what their evidence says.
///
/// A probe here is expected to fail, and to say why. The day it passes, the
/// engine was fixed: take it off this list.
///
/// None today. P7 and P12 — found by the probe round of 2026-09-28
/// (`.claude/reviews/2026-09-28/probe_scenarios.md`, F2): the push wrote the
/// server's answer to an operation over a row that still had an operation
/// queued behind it — were here until package round B (2026-09-29), which
/// made a row with operations queued show this device's version.
const probeFindings = <String, String>{};

/// The probes that only the demo's backend (`example/todo_advanced/backend`)
/// can exercise: against the backend in memory they are not run — it stamps
/// its writes a second apart, and nothing of what they look for can happen
/// there. `test/e2e/lab_probes_e2e_test.dart` runs them.
///
/// P19 found that backend paging by `updatedSince` alone, skipping rows
/// written in the same millisecond as a page's last row; it pages by
/// `(updatedSince, afterId)` since, and P19 passes against it. P28 and P34
/// need its live feed (`/ws`), which the backend in memory does not have.
const probesOfTheRealBackend = {'P19', 'P28', 'P34'};

/// [outcome] is what [probe] must come to: a pass, or — for one of
/// [findings] — the failure that finding is.
void expectProbe(
  Scenario probe,
  ScenarioOutcome outcome, {
  Map<String, String> findings = probeFindings,
}) {
  final finding = findings[probe.id];
  if (finding == null) {
    expect(outcome.passed, isTrue, reason: outcome.details);
    return;
  }
  expect(
    outcome.passed,
    isFalse,
    reason:
        '${probe.id} passes now — what it found was fixed: take it off '
        'the list of findings. ${outcome.details}',
  );
  expect(outcome.details, contains(finding));
}
