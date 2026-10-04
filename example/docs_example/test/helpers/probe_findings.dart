import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:flutter_test/flutter_test.dart';

/// The probes that fail against the current packages — engine findings, not
/// failures of the probes — with what their evidence says.
///
/// A probe here is expected to fail, and to say why. The day it passes, the
/// engine — or the protocol, or the demo's backend — was fixed: take it off
/// this list.
///
/// The edge-cases round of 2026-10-02 (`.claude/reviews/2026-10-02/
/// edge_cases.md`) found four; none is left.
///
/// Before: P40 — the demo's backend applied a write whose `_baseUpdatedAt`
/// was not a date, or not a string, as if it carried none, a delete too,
/// until the conformance round of 2026-10-02 (`conformance_round.md`) made it
/// answer `400` (`readBase`); the backend in memory answers so too. P36 —
/// half an emoji (a lone surrogate) was stored as U+FFFD on
/// every device (SQLite keeps UTF-8) and as written on the server, until the
/// core's edge fixes of 2026-10-02 (`edge_fixes_core.md`, F-8) made the
/// writer refuse it, naming the field. In a browser it failed again
/// (2026-10-03): `package:sqlite3`'s WASM build reads text up to its first
/// NUL, so the NUL title came back cut there, until the writer refused a NUL
/// and a byte order mark at the start too (2026-10-04, `nul_text_rule.md`).
/// This list is read by the VM and e2e runs only: in a browser the lab is run
/// by hand. P43 and P44, until the edge fixes of
/// the REST transport and the contract (2026-10-02,
/// `.claude/reviews/2026-10-02/edge_fixes_rest.md`). P43 — C-3 of the core
/// review (2026-09-27): a resolution was a forced push without a version, so
/// a dialog answered after another device resolved the same conflict wrote
/// over that resolution unseen; a resolution is a write based on the version
/// it was made against now, and B is asked again. P44 — a creation carried
/// no version, so the same id created on two devices was a silent overwrite;
/// a creation is sent with `If-None-Match: *`, and the backend answers one
/// over a live record `409`. P7 and P12 — found by the probe round of
/// 2026-09-28 (`.claude/reviews/2026-09-28/probe_scenarios.md`, F2): the
/// push wrote the server's answer to an operation over a row that still had
/// an operation queued behind it — were here until package round B
/// (2026-09-29), which made a row with operations queued show this device's
/// version.
const probeFindings = <String, String>{};

/// The probes that only the demo's backend (`example/backend`)
/// can exercise: against the backend in memory they are not run — it stamps
/// its writes a second apart, and nothing of what they look for can happen
/// there. `test/e2e/lab_probes_e2e_test.dart` runs them.
///
/// P19 found that backend paging by `updatedSince` alone, skipping rows
/// written in the same millisecond as a page's last row; it pages by
/// `(updatedSince, afterId)` since, and P19 passes against it. P28 and P34
/// need its live feed (`/ws`), which the backend in memory does not have.
/// P41 was written for its idempotency keys, which the backend in memory
/// did not keep — a write it answered too late was stored twice there. It
/// keeps the keys of the writes it applied since the REST edge fixes of
/// 2026-10-02 (a creation sent again must not meet its own
/// `If-None-Match: *`); P41 has not been tried against it.
const probesOfTheRealBackend = {'P19', 'P28', 'P34', 'P41'};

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
