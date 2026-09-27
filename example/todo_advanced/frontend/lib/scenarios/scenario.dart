import 'package:flutter/foundation.dart';

import '../database/database.dart';

/// Result of running one [Scenario].
@immutable
class ScenarioOutcome {
  const ScenarioOutcome.pass(this.details) : passed = true;

  const ScenarioOutcome.fail(this.details) : passed = false;

  final bool passed;

  /// Human-readable evidence: what was observed and why it passes or fails.
  final String details;
}

/// Everything a scenario needs: a scratch database that is wiped before every
/// run, the URL of the demo backend, and whom to run as.
@immutable
class ScenarioContext {
  const ScenarioContext({
    required this.db,
    required this.backendUrl,
    required this.user,
    required this.token,
  });

  final AppDatabase db;
  final String backendUrl;

  /// The signed-in user the scenario runs as.
  final String user;

  /// The scenario's own token for [user], signed in for the run — not the
  /// app's, so a scenario can sign it out without signing the app out.
  final String token;

  /// The `Authorization` header of a request the scenario makes by hand.
  Map<String, String> get authorization => {'Authorization': 'Bearer $token'};

  /// The token for `RestTransport(token: …)`, which asks before every
  /// request.
  Future<String> bearer() async => 'Bearer $token';
}

typedef ScenarioBody = Future<ScenarioOutcome> Function(
  ScenarioContext context,
);

/// A reproducible check of one sync behaviour, runnable from the UI.
///
/// Every scenario states the behaviour users rely on and then exercises the
/// real sync stack to see whether it holds.
@immutable
class Scenario {
  const Scenario({
    required this.id,
    required this.title,
    required this.expectation,
    required this.run,
  });

  /// Stable identifier, e.g. `K1-2`, matching `REVIEW_FINDINGS.md`.
  final String id;

  final String title;

  /// The behaviour that must hold for the scenario to pass.
  final String expectation;

  final ScenarioBody run;
}
