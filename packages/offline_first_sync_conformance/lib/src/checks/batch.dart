import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// `batch.*`: `POST /batch`.
const batchChecks = <Check>[
  Check(
    id: 'batch.envelope',
    group: 'batch',
    layer: Layer.http,
    title: 'POST /batch answers each op: a string opId, an integer statusCode',
    contract:
        '`statusCode` — Required: a result without an integer `statusCode` is '
        'an error of that operation. … An answer the client cannot read (not '
        'JSON, a result without a string `opId`, a `409` whose `error` is not '
        'an object) fails the whole push like a lost connection.',
    section: 'Batch Push / Status Codes',
    why:
        'With RestTransport(enableBatch: true) every push goes through it: an '
        'answer the client cannot read fails every push, and is sent again on '
        'every sync.',
    tier: Tier.stuck,
    run: _envelope,
  ),
  Check(
    id: 'batch.mixed',
    group: 'batch',
    layer: Layer.http,
    title: 'A mixed batch: each op answered like a single request',
    contract:
        'Each result of a `POST /batch` answer is read like the answer to a '
        'single request with its `statusCode` … `409`, `412`, `428` -> '
        '`PushConflict` (parses `error` as a conflict).',
    section: 'Batch Push / Status Codes',
    why:
        'A batch that applies a stale op, or answers a conflict without the '
        'record, loses another device\'s change or leaves the op stuck — '
        'without one request to show for it.',
    tier: Tier.stuck,
    run: _mixed,
  ),
  Check(
    id: 'batch.replay',
    group: 'batch',
    layer: Layer.http,
    title: 'The same ops again: the same answers, nothing applied twice',
    contract:
        'The opId is the operation\'s idempotency key, as the header is for a '
        'single request: an operation seen before gets the answer it got then.',
    section: 'Batch Push',
    why:
        'A batch whose answer was lost is sent again whole: applied again, '
        'its updates meet their own writes as conflicts.',
    tier: Tier.dataLoss,
    run: _replay,
  ),
  Check(
    id: 'batch.size',
    group: 'batch',
    layer: Layer.http,
    title: 'RestTransport\'s default batch of 100 ops, or the size it takes',
    contract:
        '`batchSize` — Maximum number of operations per batch request '
        '(default 100). … A result without an integer `statusCode`, or no '
        'result for an operation, is an error of that operation (counted).',
    section: 'RestTransport Configuration / Status Codes',
    why:
        'A batch the server refuses for its size fails every push until the '
        'app sends smaller ones; one answered with results missing counts '
        'those ops as errors.',
    tier: Tier.stuck,
    run: _size,
  ),
];

Map<String, Object?> _upsert(
  CheckContext ctx,
  String id, {
  String? base,
  String? opId,
  int? n,
}) => {
  'opId': opId ?? ctx.fixtures.key(),
  'kind': ctx.options.kind,
  'id': id,
  'type': 'upsert',
  'payload': {'id': id, ...ctx.fixtures.body(n)},
  'baseUpdatedAt': ?base,
};

Map<String, Object?> _delete(CheckContext ctx, String id, {String? base}) => {
  'opId': ctx.fixtures.key(),
  'kind': ctx.options.kind,
  'id': id,
  'type': 'delete',
  'baseUpdatedAt': ?base,
};

/// The answer of [exchange] read as the client reads it: one result per
/// opId, or what makes it unreadable.
({Map<String, Map<String, Object?>> byOpId, String? problem}) _results(
  Exchange exchange,
) {
  if (!exchange.ok) {
    return (byOpId: const {}, problem: 'answered ${exchange.statusLine}');
  }
  final body = exchange.object;
  final results = body?['results'];
  if (body == null || results is! List) {
    return (
      byOpId: const {},
      problem:
          'answered ${exchange.status} without a "results" array: '
          '${exchange.statusLine}',
    );
  }
  final byOpId = <String, Map<String, Object?>>{};
  for (final (index, result) in results.indexed) {
    if (result is! Map<String, Object?>) {
      return (byOpId: byOpId, problem: 'result $index is not an object');
    }
    final opId = result['opId'];
    if (opId is! String) {
      return (
        byOpId: byOpId,
        problem:
            'result $index has no string opId (${jsonEncode(opId)}): the client '
            'cannot read the answer, and the whole push fails',
      );
    }
    final error = result['error'];
    if (conflictStatuses.contains(result['statusCode']) &&
        error != null &&
        error is! Map) {
      return (
        byOpId: byOpId,
        problem:
            'the ${result['statusCode']} of $opId has an "error" that is not an '
            'object (${jsonEncode(error)}): the whole push fails',
      );
    }
    byOpId[opId] = result;
  }
  return (byOpId: byOpId, problem: null);
}

/// The record a conflict result carries: `error.current`,
/// `error.serverData`, `error` itself — or, without `error`, the result's.
Map<String, Object?>? _conflictRecord(Map<String, Object?> result) {
  final error = result['error'];
  return conflictRecordOf(error is Map<String, Object?> ? error : result);
}

Future<Verdict> _envelope(CheckContext ctx) async {
  final support = await ctx.batchSupport();
  if (support == BatchSupport.noEndpoint ||
      support == BatchSupport.kindNotServed) {
    ctx.advise((await ctx.batchSkipReason())!);
    return Verdict.skip(
      (await ctx.batchSkipReason())!,
      decisive: ctx.batchProbe,
    );
  }
  final a = ctx.fixtures.newId('batch');
  final b = ctx.fixtures.newId('batch');
  final ops = [_upsert(ctx, a), _upsert(ctx, b)];
  final answer = await ctx.wire.batch(ops);
  final read = _results(answer);
  if (read.problem != null) {
    return Verdict.fail('POST /batch ${read.problem}.', decisive: answer);
  }
  final wrong = <String>[];
  for (final op in ops) {
    final opId = op['opId']! as String;
    final result = read.byOpId[opId];
    if (result == null) {
      wrong.add(
        'no result for $opId: an error of that operation, counted, although '
        'it may have been applied',
      );
      continue;
    }
    final status = result['statusCode'];
    if (status is! int) {
      wrong.add(
        'the result of $opId has no integer statusCode '
        '(${jsonEncode(status)}): an error of that operation',
      );
    } else if (status < 200 || status >= 300) {
      wrong.add('the upsert of a new record $opId answered $status');
    } else if (result['data'] != null && recordOf(result['data']) == null) {
      wrong.add(
        'the "data" of $opId is not the record: '
        '${jsonEncode(result['data'])}',
      );
    }
  }
  if (wrong.isNotEmpty) {
    return Verdict.fail('${wrong.join('; ')}.', decisive: answer);
  }
  final withData = read.byOpId.values.where((r) => r['data'] != null).length;
  return Verdict.pass(
    'Two upserts of new records: one result each, under its opId, with an '
    'integer 2xx statusCode'
    '${withData == 2 ? ' and the record in "data"' : ' (no "data": the client '
              'gets the records at its next pull)'}.',
    decisive: answer,
  );
}

Future<Verdict> _mixed(CheckContext ctx) async {
  final skip = await ctx.batchSkipReason();
  if (skip != null) return Verdict.skip(skip, decisive: ctx.batchProbe);
  final fixtures = ctx.fixtures;
  final fresh = await fixtures.create('batch-fresh');
  final staleFirst = await fixtures.create('batch-stale');
  final stale = await newer(ctx, staleFirst);
  final deleted = await fixtures.create('batch-delete');
  final created = fixtures.newId('batch-new');
  final unknown = fixtures.newId('batch-unknown');
  const updateMark = 1000001;
  final ops = [
    _upsert(ctx, created),
    _upsert(ctx, fresh.id, base: fresh.base, n: updateMark),
    _upsert(ctx, stale.id, base: staleFirst.base),
    _delete(ctx, deleted.id, base: deleted.base),
    _delete(ctx, unknown),
  ];
  final answer = await ctx.wire.batch(ops);
  final read = _results(answer);
  if (read.problem != null) {
    return Verdict.fail('POST /batch ${read.problem}.', decisive: answer);
  }
  int? status(int op) {
    final value = read.byOpId[ops[op]['opId']]?['statusCode'];
    return value is int ? value : null;
  }

  bool ok(int? status) => status != null && status >= 200 && status < 300;
  final wrong = <String>[];
  final names = [
    'the create of $created',
    'the update of ${fresh.id} based on its version',
    'the update of ${stale.id} based on the version before',
    'the delete of ${deleted.id} based on its version',
    'the delete of $unknown, an id nobody used',
  ];
  for (var op = 0; op < ops.length; op++) {
    if (read.byOpId[ops[op]['opId']] == null) {
      wrong.add('no result for ${names[op]}');
    }
  }
  if (!ok(status(0))) wrong.add('${names[0]} answered ${status(0)}');
  if (!ok(status(1))) wrong.add('${names[1]} answered ${status(1)}');
  if (ok(status(2))) {
    wrong.add(
      '${names[2]} was applied (${status(2)}): it overwrote a change it never '
      'saw',
    );
  } else if (!conflictStatuses.contains(status(2))) {
    wrong.add('${names[2]} answered ${status(2)}, not 409');
  } else {
    final record = _conflictRecord(read.byOpId[ops[2]['opId']]!);
    if (record == null) {
      wrong.add(
        'the ${status(2)} of ${names[2]} carries no record in "error": an '
        'error of the operation, counted',
      );
    } else if (!sameInstant(
      parsedTimestamp(rawUpdatedAtOf(record)),
      stale.at,
    )) {
      wrong.add(
        'the ${status(2)} carries version '
        '${jsonEncode(rawUpdatedAtOf(record))}, the server has '
        '${jsonEncode(stale.raw)}',
      );
    }
  }
  if (!ok(status(3))) wrong.add('${names[3]} answered ${status(3)}');
  if (!ok(status(4)) && status(4) != 404) {
    wrong.add('${names[4]} answered ${status(4)}, not 404 or 2xx');
  }

  final from = fresh.at.isBefore(deleted.at) ? fresh.at : deleted.at;
  final effects = await walk(
    ctx,
    since: from.subtract(const Duration(milliseconds: 1)),
    limit: 100,
    maxPages: 40,
  );
  final field = fixtures.variedField;
  final createdNow = effects.last(created);
  final freshNow = effects.last(fresh.id);
  final staleNow = effects.last(stale.id);
  final deletedNow = effects.last(deleted.id);
  if (ok(status(0)) && createdNow == null) {
    wrong.add(
      'no pull brings $created, though its create answered ${status(0)}',
    );
  }
  if (ok(status(1)) &&
      field != null &&
      jsonEncode(freshNow?[field]) != jsonEncode(fixtures.markOf(updateMark))) {
    wrong.add(
      '${fresh.id} holds ${valueOf(freshNow, field)} in $field after its '
      'update answered ${status(1)}',
    );
  }
  if (!ok(status(2)) &&
      !sameInstant(
        staleNow == null ? null : parsedTimestamp(rawUpdatedAtOf(staleNow)),
        stale.at,
      )) {
    wrong.add('${stale.id} changed although its update was refused');
  }
  if (ok(status(3)) &&
      (deletedNow == null || rawDeletedAtOf(deletedNow) == null)) {
    wrong.add(
      '${deleted.id} does not page out as a tombstone after its delete '
      'answered ${status(3)}',
    );
  }
  final statuses = [for (var op = 0; op < ops.length; op++) status(op)];
  if (wrong.isNotEmpty) {
    return Verdict.fail(
      'One batch of five ops answered ${statuses.join(', ')}: '
      '${wrong.join('; ')}.',
      decisive: answer,
    );
  }
  return Verdict.pass(
    'One batch — a create, an update on its version, an update on the '
    'version before, a delete, a delete of an unknown id — answered '
    '${statuses.join(', ')}; the conflict carries the record at the server\'s '
    'version, and a pull shows each effect.',
    decisive: answer,
  );
}

Future<Verdict> _replay(CheckContext ctx) async {
  final skip = await ctx.batchSkipReason();
  if (skip != null) return Verdict.skip(skip, decisive: ctx.batchProbe);
  final existing = await ctx.fixtures.create('batch-replay');
  final created = ctx.fixtures.newId('batch-replay');
  final ops = [
    _upsert(ctx, created),
    _upsert(ctx, existing.id, base: existing.base),
  ];
  final first = await ctx.wire.batch(ops);
  final firstRead = _results(first);
  if (firstRead.problem != null) {
    throw SetupFailure('POST /batch ${firstRead.problem}', first);
  }
  await Future<void>.delayed(const Duration(milliseconds: 5));
  final again = await ctx.wire.batch(ops);
  final againRead = _results(again);
  if (againRead.problem != null) {
    return Verdict.fail(
      'The same batch sent again ${againRead.problem}.',
      decisive: again,
    );
  }
  final wrong = <String>[];
  for (final op in ops) {
    final opId = op['opId']! as String;
    final before = firstRead.byOpId[opId];
    final after = againRead.byOpId[opId];
    final what = 'the ${op['type']} of ${op['id']}';
    if (before == null || after == null) {
      wrong.add('no result for $what');
      continue;
    }
    if (before['statusCode'] != after['statusCode']) {
      wrong.add(
        '$what answered ${before['statusCode']}, then '
        '${after['statusCode']}'
        '${conflictStatuses.contains(after['statusCode']) ? ' — a conflict '
                  'with its own first send' : ''}',
      );
      continue;
    }
    final versionBefore = recordOf(before['data']) == null
        ? null
        : parsedTimestamp(rawUpdatedAtOf(recordOf(before['data'])!));
    final versionAfter = recordOf(after['data']) == null
        ? null
        : parsedTimestamp(rawUpdatedAtOf(recordOf(after['data'])!));
    if (versionBefore != null &&
        versionAfter != null &&
        !sameInstant(versionBefore, versionAfter)) {
      wrong.add(
        '$what was applied again: version ${clientForm(versionBefore)}, then '
        '${clientForm(versionAfter)}',
      );
    }
  }
  final now = await find(ctx, existing.id, from: existing.at);
  final firstVersion = recordOf(firstRead.byOpId[ops[1]['opId']]?['data']);
  if (firstVersion != null &&
      now != null &&
      !sameInstant(
        parsedTimestamp(rawUpdatedAtOf(now)),
        parsedTimestamp(rawUpdatedAtOf(firstVersion)),
      )) {
    wrong.add(
      '${existing.id} is at ${jsonEncode(rawUpdatedAtOf(now))} after the '
      'replay, not at the version its first send made '
      '(${jsonEncode(rawUpdatedAtOf(firstVersion))})',
    );
  }
  if (wrong.isNotEmpty) {
    return Verdict.fail(
      'The same two ops (same opIds) sent again: ${wrong.join('; ')}.',
      decisive: again,
    );
  }
  return Verdict.pass(
    'The same two ops sent again under their opIds answered as before '
    '(${[for (final op in ops) againRead.byOpId[op['opId']]!['statusCode']].join(', ')}), '
    'and nothing was applied twice.',
    decisive: again,
  );
}

Future<Verdict> _size(CheckContext ctx) async {
  final skip = await ctx.batchSkipReason();
  if (skip != null) return Verdict.skip(skip, decisive: ctx.batchProbe);
  Exchange? refusedFirst;
  for (final size in const [100, 50, 25, 10, 5, 2]) {
    final ops = [
      for (var i = 0; i < size; i++) _upsert(ctx, ctx.fixtures.newId('size')),
    ];
    final answer = await ctx.wire.batch(ops);
    if (!answer.ok) {
      refusedFirst ??= answer;
      continue;
    }
    final read = _results(answer);
    if (read.problem != null) {
      return Verdict.fail(
        'A batch of $size ops ${read.problem}.',
        decisive: answer,
      );
    }
    final missing = [
      for (final op in ops)
        if (!read.byOpId.containsKey(op['opId'])) op['id'],
    ];
    final notOk = [
      for (final result in read.byOpId.values)
        if (result['statusCode'] case final int status
            when status < 200 || status >= 300)
          status,
    ];
    if (missing.isNotEmpty) {
      return Verdict.fail(
        'A batch of $size ops answered ${read.byOpId.length} results: no '
        'result for ${missing.length} of them (the first: ${missing.first}) — '
        'each an error of its operation, counted, although it may have been '
        'applied.',
        decisive: answer,
      );
    }
    if (notOk.isNotEmpty) {
      return Verdict.fail(
        'A batch of $size upserts of new records answered ${notOk.length} of '
        'them with ${notOk.toSet().join(', ')}.',
        decisive: answer,
      );
    }
    if (size == 100) {
      return Verdict.pass(
        '100 upserts — RestTransport\'s default batchSize — in one request: '
        '100 results, each a 2xx.',
        decisive: answer,
      );
    }
    ctx.advise(
      'RestTransport(batchSize: $size) at most: the server refuses a batch '
      'of 100 (${refusedFirst!.status}) — the default would fail every push.',
    );
    return Verdict.pass(
      'A batch of 100 ops — RestTransport\'s default batchSize — was refused '
      '(${refusedFirst.statusLine}); one of $size was answered op by op. An '
      'app sets batchSize: $size at most (see "Settings your app needs").',
      decisive: refusedFirst,
    );
  }
  return Verdict.fail(
    'No batch of 100, 50, 25, 10, 5 or 2 ops was taken: '
    '${refusedFirst?.statusLine}.',
    decisive: refusedFirst,
  );
}
