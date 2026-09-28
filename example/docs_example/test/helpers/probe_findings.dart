import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:flutter_test/flutter_test.dart';

/// The probes that fail against the current packages — engine findings of
/// the probe round of 2026-09-28 (`.claude/reviews/2026-09-28/
/// probe_scenarios.md`), not failures of the probes — with what their
/// evidence says.
///
/// A probe here is expected to fail, and to say why. The day it passes, the
/// engine was fixed: take it off this list.
const probeFindings = {
  // The push writes the server's answer to an operation over a row that
  // still has an operation queued behind it.
  'P7':
      'the write-back of the batch before put the older version into the '
      'row',
  'P12': 'A row deleted here came back',
};

/// The probes that fail against the demo's backend
/// (`example/todo_advanced/backend`) — findings of that server, not of the
/// packages — with what their evidence says. Against the backend in memory
/// they are not run: it stamps its writes a second apart, and nothing of
/// what they look for can happen there.
const demoBackendFindings = {
  // It serves a page by `updatedSince` alone and ignores `afterId`.
  'P19': 'The server serves a page by updatedSince alone and ignores afterId',
};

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
