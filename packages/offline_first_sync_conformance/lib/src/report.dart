import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// What the clean-up at the end of a run did with the kit's records.
@immutable
final class CleanUp {
  const CleanUp({
    required this.written,
    required this.deleted,
    required this.absent,
    required this.left,
  });

  /// The ids the kit wrote, or meant to.
  final int written;

  /// Deleted at the end (a 2xx): tombstones now, on a server that keeps them.
  final int deleted;

  /// Not there to delete (a 404): writes the server refused, ids only
  /// checked.
  final int absent;

  /// Refused: the id, and what the delete answered.
  final Map<String, String> left;

  Map<String, Object?> toJson() => {
    'written': written,
    'deleted': deleted,
    'absent': absent,
    'left': left,
  };
}

/// A run's results.
@immutable
final class ConformanceReport {
  const ConformanceReport({
    required this.baseUrl,
    required this.kind,
    required this.runId,
    required this.startedAt,
    required this.took,
    required this.results,
    required this.advice,
    required this.cleanUp,
    required this.notes,
  });

  final Uri baseUrl;
  final String kind;
  final String runId;
  final DateTime startedAt;
  final Duration took;
  final List<CheckResult> results;

  /// The settings the server needs of its apps.
  final List<String> advice;
  final CleanUp cleanUp;

  /// What the run changed of what it was given (a sample's reserved
  /// fields).
  final List<String> notes;

  int count(Outcome outcome) =>
      results.where((result) => result.outcome == outcome).length;

  /// Whether no check FAILed.
  bool get passed => count(Outcome.fail) == 0;

  /// The FAILs, the costliest first, then in the order they were made.
  List<CheckResult> get fixFirst {
    final failed =
        [
          for (final (index, result) in results.indexed)
            if (result.outcome == Outcome.fail) (index, result),
        ]..sort((a, b) {
          final byTier = a.$2.tier.rank.compareTo(b.$2.tier.rank);
          return byTier != 0 ? byTier : a.$1.compareTo(b.$1);
        });
    return [for (final (_, result) in failed) result];
  }

  /// `41 PASS · 0 FAIL · 3 SKIP`.
  String get totals =>
      '${count(Outcome.pass)} PASS · ${count(Outcome.fail)} FAIL · '
      '${count(Outcome.skip)} SKIP';

  Map<String, Object?> toJson() => {
    'tool': 'offline_first_sync_conformance',
    'server': baseUrl.toString(),
    'kind': kind,
    'run': runId,
    'startedAt': startedAt.toIso8601String(),
    'tookMs': took.inMilliseconds,
    'totals': {
      for (final outcome in Outcome.values) outcome.name: count(outcome),
    },
    'passed': passed,
    'fixFirst': [for (final result in fixFirst) result.id],
    'advice': advice,
    'notes': notes,
    'records': cleanUp.toJson(),
    'checks': [for (final result in results) _cappedJson(result)],
  };

  /// A check's JSON with at most [_keptExchanges] of its exchanges — a poll
  /// makes hundreds — and the decisive one always.
  static Map<String, Object?> _cappedJson(CheckResult result) {
    final json = result.toJson();
    final exchanges = json['exchanges']! as List<Object?>;
    if (exchanges.length > _keptExchanges) {
      json['exchanges'] = exchanges.sublist(0, _keptExchanges);
      json['exchangesOmitted'] = exchanges.length - _keptExchanges;
    }
    return json;
  }

  static const _keptExchanges = 30;
}

/// The report as JSON.
String jsonReport(ConformanceReport report) =>
    '${const JsonEncoder.withIndent('  ').convert(report.toJson())}\n';

/// The report as Markdown: the totals, a table per layer, what to fix
/// first, the curl of every FAIL, the settings the server needs, what the
/// run left on the server, and every check with its request and response.
String markdownReport(ConformanceReport report) {
  final out = StringBuffer()
    ..writeln('# Backend conformance: ${report.baseUrl}, kind `${report.kind}`')
    ..writeln()
    ..writeln(
      '**${report.totals}** — run `${report.runId}`, '
      '${report.startedAt.toIso8601String()}, '
      '${(report.took.inMilliseconds / 1000).toStringAsFixed(1)} s. The '
      'contract: `docs/backend-transport.md` of offline_first_sync_drift.',
    )
    ..writeln();
  for (final note in report.notes) {
    out
      ..writeln('> $note')
      ..writeln();
  }
  for (final (layer, title) in const [
    (Layer.http, 'The HTTP contract'),
    (
      Layer.client,
      'The real client (RestTransport + SyncEngine, the live feed)',
    ),
  ]) {
    final results = [
      for (final result in report.results)
        if (result.layer == layer) result,
    ];
    if (results.isEmpty) continue;
    out
      ..writeln('## $title')
      ..writeln()
      ..writeln('| Check | Result | What it tests | Evidence |')
      ..writeln('|---|---|---|---|');
    for (final result in results) {
      out.writeln(
        '| `${result.id}` | **${result.outcome.label}** | ${_cell(result.title)} '
        '| ${_cell(result.evidence)} |',
      );
    }
    out.writeln();
  }

  out
    ..writeln('## What to fix first')
    ..writeln();
  final fixFirst = report.fixFirst;
  if (fixFirst.isEmpty) {
    out.writeln('Nothing: no check failed.');
  }
  for (final (index, result) in fixFirst.indexed) {
    out.writeln(
      '${index + 1}. **`${result.id}`** (${result.tier.label}) — '
      '${result.why}',
    );
  }
  out.writeln();

  if (fixFirst.isNotEmpty) {
    out
      ..writeln('## The curl of every FAIL')
      ..writeln()
      ..writeln(
        'The token is read from the shell: `export '
        'CONFORMANCE_TOKEN=<token>` first.',
      )
      ..writeln();
    for (final result in fixFirst) {
      final decisive = result.decisive;
      out
        ..writeln('### `${result.id}`')
        ..writeln();
      if (decisive == null) {
        out
          ..writeln('(No request decided it.)')
          ..writeln();
        continue;
      }
      out
        ..writeln('```sh')
        ..writeln(decisive.curl())
        ..writeln('```')
        ..writeln()
        ..writeln('It answered:')
        ..writeln()
        ..writeln('```http')
        ..writeln(_response(decisive))
        ..writeln('```')
        ..writeln();
    }
  }

  out
    ..writeln('## Settings your app needs')
    ..writeln();
  if (report.advice.isEmpty) {
    out.writeln('None beyond the defaults of RestTransport.');
  }
  for (final advice in report.advice) {
    out.writeln('- $advice');
  }
  out
    ..writeln()
    ..writeln('## What the kit left on the server')
    ..writeln();
  final cleanUp = report.cleanUp;
  out.writeln(
    'The kit wrote ${cleanUp.written} id(s), all starting with '
    '`conformance-${report.runId}-`. At the end it deleted ${cleanUp.deleted} '
    '(with `X-Force-Delete`: tombstones now, which your server purges as it '
    'purges any), ${cleanUp.absent} were not there to delete (404)'
    '${cleanUp.left.isEmpty ? ', and none was refused.' : ', and '
              '${cleanUp.left.length} were refused:'}',
  );
  for (final MapEntry(:key, :value) in cleanUp.left.entries) {
    out.writeln('- `$key`: $value');
  }
  out
    ..writeln()
    ..writeln('## Every check')
    ..writeln();
  for (final result in report.results) {
    out
      ..writeln('### `${result.id}` — ${result.outcome.label}')
      ..writeln()
      ..writeln('${result.title}. ${result.evidence}')
      ..writeln()
      ..writeln('> ${result.contract} — *${result.section}*')
      ..writeln();
    final decisive = result.decisive;
    if (decisive != null) {
      out
        ..writeln(
          '`${decisive.requestLine}` → `${_inline(decisive.statusLine)}` '
          '(${result.exchanges.length} request(s), '
          '${result.took.inMilliseconds} ms)',
        )
        ..writeln();
    }
  }
  return out.toString();
}

String _cell(String text) => text.replaceAll('|', r'\|').replaceAll('\n', ' ');

String _inline(String text) => text.replaceAll('`', "'");

String _response(Exchange exchange) {
  if (exchange.status == null) return 'no answer: ${exchange.error}';
  final lines = [
    'HTTP ${exchange.status}',
    for (final MapEntry(:key, :value) in exchange.responseHeaders.entries)
      '$key: $value',
    '',
    shownBody(exchange.responseBody),
  ];
  return lines.join('\n').trimRight();
}
