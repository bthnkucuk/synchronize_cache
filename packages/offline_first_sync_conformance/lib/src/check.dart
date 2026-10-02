import 'package:meta/meta.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// What a check found.
enum Outcome {
  /// The server does what the contract says.
  pass,

  /// It does not: the evidence says what came back instead.
  fail,

  /// The check could not be made: the server does not offer what it needs
  /// (an optional feature, a hook), or its set-up failed.
  skip;

  String get label => name.toUpperCase();
}

/// Which client the check talks through.
enum Layer {
  /// The HTTP contract, request by request (`package:http`).
  http,

  /// The real client: `RestTransport` and `SyncEngine`, and the live feed.
  client,
}

/// How much a FAIL costs the client — the order of "what to fix first".
enum Tier {
  /// Nothing syncs.
  nothingSyncs(1, 'Nothing syncs'),

  /// Changes are lost, or never reach the other devices.
  dataLoss(2, 'Changes are lost or never arrive'),

  /// Operations get stuck, or are sent again and again.
  stuck(3, 'Operations get stuck or are sent for ever'),

  /// A browser client cannot read what it needs.
  browsers(4, 'Browser clients'),

  /// An optional part of the contract.
  optional(5, 'Optional');

  const Tier(this.rank, this.label);

  final int rank;
  final String label;
}

/// A check's verdict, before the run adds its timing and its exchanges.
@immutable
final class Verdict {
  const Verdict._(this.outcome, this.evidence, this.decisive, this.tier);

  /// The server does what the contract says; [evidence] says what was seen.
  const Verdict.pass(String evidence, {Exchange? decisive})
    : this._(Outcome.pass, evidence, decisive, null);

  /// It does not; [decisive] is the exchange that shows it (the check's
  /// last one when null). [tier], when the failure costs less than the
  /// check's usual one.
  const Verdict.fail(String evidence, {Exchange? decisive, Tier? tier})
    : this._(Outcome.fail, evidence, decisive, tier);

  /// The check could not be made, and [evidence] says why.
  const Verdict.skip(String evidence, {Exchange? decisive})
    : this._(Outcome.skip, evidence, decisive, null);

  final Outcome outcome;
  final String evidence;
  final Exchange? decisive;

  /// What this FAIL costs, when it is not the check's [Check.tier].
  final Tier? tier;
}

/// Thrown by a check's set-up — a record it needs that the server would not
/// store — to skip the check with [reason].
final class SetupFailure implements Exception {
  SetupFailure(this.reason, [this.exchange]);

  final String reason;
  final Exchange? exchange;

  @override
  String toString() => 'Set-up failed: $reason';
}

/// One check of the contract.
@immutable
final class Check {
  const Check({
    required this.id,
    required this.group,
    required this.layer,
    required this.title,
    required this.contract,
    required this.section,
    required this.why,
    required this.tier,
    required this.run,
  });

  /// `paging.walk`.
  final String id;

  /// What `--only` selects it by: `paging`.
  final String group;
  final Layer layer;

  /// What it checks, in a few words.
  final String title;

  /// The sentence of `docs/backend-transport.md` it tests.
  final String contract;

  /// The section of `docs/backend-transport.md` the sentence is in.
  final String section;

  /// What a FAIL costs the client, for "what to fix first".
  final String why;
  final Tier tier;

  /// Makes the check.
  final Future<Verdict> Function(CheckContext context) run;
}

/// A check as it was made.
@immutable
final class CheckResult {
  const CheckResult({
    required this.id,
    required this.group,
    required this.layer,
    required this.title,
    required this.contract,
    required this.section,
    required this.why,
    required this.tier,
    required this.outcome,
    required this.evidence,
    required this.exchanges,
    required this.decisive,
    required this.took,
  });

  final String id;
  final String group;
  final Layer layer;
  final String title;
  final String contract;
  final String section;
  final String why;
  final Tier tier;
  final Outcome outcome;
  final String evidence;

  /// Every request the check made, in order.
  final List<Exchange> exchanges;

  /// The one that decided it, when it made any.
  final Exchange? decisive;
  final Duration took;

  Map<String, Object?> toJson() => {
    'id': id,
    'group': group,
    'layer': layer.name,
    'title': title,
    'outcome': outcome.name,
    'contract': contract,
    'section': section,
    'why': why,
    'tier': tier.rank,
    'evidence': evidence,
    'tookMs': took.inMilliseconds,
    'decisive': ?(decisive == null
        ? null
        : {...decisive!.toJson(), 'curl': decisive!.curl()}),
    'exchanges': [for (final exchange in exchanges) exchange.toJson()],
  };
}
