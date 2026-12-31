import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// `health`, `auth.401`, `upsert.*`, `fetch.*`, `delete.*`: the endpoints of
/// one record.
const basicChecks = <Check>[
  Check(
    id: 'health',
    group: 'health',
    layer: Layer.http,
    title: 'GET /health answers 2xx',
    contract:
        'Any `2xx` status means the server is available. The response body '
        'is irrelevant.',
    section: 'Health: Availability Check',
    why:
        'RestTransport.health() says false: an app that shows whether the '
        'server can be reached shows that it cannot. SyncEngine never calls '
        'it.',
    tier: Tier.optional,
    run: _health,
  ),
  Check(
    id: 'auth.401',
    group: 'auth',
    layer: Layer.http,
    title: 'No token or an unknown one: 401',
    contract:
        '`401` — Sent once more with renewed credentials (`refreshToken`); a '
        'second `401` is an error. … A `403` is not counted.',
    section: 'Status Codes',
    why:
        'The client renews its sign-in only after a 401. Anything else for an '
        'expired token — a 403, a 200 with nothing in it — and the app never '
        'signs in again; a server that takes any token serves anybody.',
    tier: Tier.nothingSyncs,
    run: _auth,
  ),
  Check(
    id: 'upsert.create',
    group: 'upsert',
    layer: Layer.http,
    title: 'PUT of a new id creates the record and answers it',
    contract:
        'Creates or updates an entity (upsert). The client generates the `id` '
        '(UUID) itself. … Always return the saved record from a successful '
        'write: the client re-bases its queued edits of that record onto the '
        'returned `updated_at`.',
    section: 'Push: Creating/Updating a Single Entity',
    why:
        'Without the record in the answer the client keeps no version of its '
        'own write: its next edit of the row is based on no version, or an '
        'old one, and meets its own write as a conflict.',
    tier: Tier.nothingSyncs,
    run: _create,
  ),
  Check(
    id: 'fetch.record',
    group: 'fetch',
    layer: Layer.http,
    title: 'GET /<kind>/<id>: the record, or 404',
    contract:
        '`200` Found (`FetchSuccess`) … `404` Not found (`FetchNotFound`) … '
        '`SyncEngine` only calls it from `dropStuckOperations()`, to make the '
        'local row what the server holds.',
    section: 'Fetch: Retrieving a Single Entity',
    why:
        'dropStuckOperations() replaces the local row with what GET answers, '
        'and removes it on a 404: a wrong answer writes the wrong row, or '
        'deletes a row the server has.',
    tier: Tier.optional,
    run: _fetch,
  ),
  Check(
    id: 'fetch.encoded-id',
    group: 'fetch',
    layer: Layer.http,
    title: 'An id that needs percent-encoding comes back as it was',
    contract:
        '`PUT /{kind}/{id}` — RestTransport encodes the id as exactly one path '
        'segment (`a b:ç` is `a%20b:%C3%A7`): the id in the path is the '
        'record\'s id, decoded once.',
    section: 'Push: Creating/Updating a Single Entity',
    why:
        'A record stored under the still-encoded (or twice-decoded) id is '
        'another record: the client\'s row and the server\'s never meet, and '
        'every write of it is a new record.',
    tier: Tier.stuck,
    run: _encodedId,
  ),
  Check(
    id: 'upsert.fresh-base',
    group: 'upsert',
    layer: Layer.http,
    title: 'A write based on the current version is accepted',
    contract:
        '`_baseUpdatedAt` — timestamp of the version the client based its '
        'changes on. The server compares it with the current `updated_at` of '
        'the record to detect conflicts. … Compare the two values as points '
        'in time, not as strings.',
    section: 'Push / Comparing Versions',
    why:
        'Every edit of a record the client has already synced is a conflict: '
        'nothing it changes reaches the server without a resolution, and '
        'clientWins or a merge force-push it every time.',
    tier: Tier.nothingSyncs,
    run: _freshBase,
  ),
  Check(
    id: 'upsert.stale-base',
    group: 'upsert',
    layer: Layer.http,
    title: 'A write based on another version: 409 with the record',
    contract:
        'if (X-Force-Update != true) AND (_baseUpdatedAt exists) AND '
        '(instant(existing.updated_at) != instant(_baseUpdatedAt)) then '
        'return 409 Conflict. … A `409` without the record is not a conflict '
        'the client can resolve.',
    section: 'Server-Side Conflicts',
    why:
        'A stale write that is applied overwrites another device\'s change '
        'without anyone knowing; a 409 without the record is an error that '
        'uses up the operation\'s attempts until it is stuck.',
    tier: Tier.dataLoss,
    run: _staleBase,
  ),
  Check(
    id: 'upsert.force',
    group: 'upsert',
    layer: Layer.http,
    title: 'X-Force-Update, under a key of its own, is applied',
    contract:
        'When the server sees `X-Force-Update: true`, it **skips** the '
        '`_baseUpdatedAt` check and saves the data unconditionally. … A force '
        'push is a request of its own, with its own `X-Idempotency-Key` — not '
        'the key of the request that was answered with the `409`.',
    section: 'Force Push: Forced Update',
    why:
        'clientWins, merge and autoPreserve all end in a force push: refused '
        '(or answered with the stored 409), the conflict is never resolved '
        'and the edit never arrives.',
    tier: Tier.stuck,
    run: _force,
  ),
  Check(
    id: 'upsert.unreadable-base',
    group: 'upsert',
    layer: Layer.http,
    title: 'A base the server cannot read is a 400, on PUT and DELETE',
    contract:
        '`_baseUpdatedAt` — timestamp of the version the client based its '
        'changes on. The server compares it with the current `updated_at` of '
        'the record to detect conflicts. … Absent for new records — a base '
        'that is there but not a time cannot be compared, and is a client '
        'error, not an absent base.',
    section: 'Push: Creating/Updating a Single Entity',
    why:
        'A write whose base the server cannot read, applied as if it had '
        'none, skips its conflict check: it overwrites another device\'s '
        'change. The library never sends one; an older or hand-written client '
        'does.',
    tier: Tier.dataLoss,
    run: _unreadableBase,
  ),
  Check(
    id: 'delete.tombstone',
    group: 'delete',
    layer: Layer.http,
    title: 'DELETE leaves a tombstone that pages out',
    contract:
        'Instead of physically deleting a record, the server sets '
        '`deleted_at`. … Any `2xx` answers a delete. … a record must not land '
        'behind [a position the client has passed].',
    section: 'Soft Delete / Delete: Deleting an Entity',
    why:
        'The other devices of the user learn of a delete only from the '
        'tombstone a pull brings them: without it they keep showing the '
        'record, for good.',
    tier: Tier.dataLoss,
    run: _tombstone,
  ),
  Check(
    id: 'delete.stale-base',
    group: 'delete',
    layer: Layer.http,
    title: 'A delete based on another version: 409 with the record',
    contract:
        '`_baseUpdatedAt` — Version timestamp for conflict detection … `409` '
        'Version conflict.',
    section: 'Delete: Deleting an Entity',
    why:
        'A delete applied over a version it never saw throws away another '
        'device\'s change without a conflict.',
    tier: Tier.dataLoss,
    run: _deleteStale,
  ),
  Check(
    id: 'delete.force',
    group: 'delete',
    layer: Layer.http,
    title: 'X-Force-Delete, under a key of its own, deletes',
    contract:
        '`X-Force-Delete` — `true` — skip conflict checks … for a force delete '
        '`{opId}:force:e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` '
        '(the SHA-256 fingerprint of an empty body).',
    section: 'Delete: Deleting an Entity',
    why:
        'A delete that met a conflict and was resolved for the client is sent '
        'with X-Force-Delete: refused, it never happens.',
    tier: Tier.stuck,
    run: _deleteForce,
  ),
  Check(
    id: 'delete.missing',
    group: 'delete',
    layer: Layer.http,
    title: 'DELETE of an unknown id: 404 or 2xx',
    contract:
        '`404` Not found (the client takes it as done) … Any `2xx` answers a '
        'delete.',
    section: 'Delete: Deleting an Entity / Status Codes',
    why:
        'Any other answer — a 410 Gone, a 400 — is an error the client counts: '
        'the delete of a record that is already gone is retried until it is '
        'stuck.',
    tier: Tier.stuck,
    run: _deleteMissing,
  ),
];

Future<Verdict> _health(CheckContext ctx) async {
  final health = await ctx.wire.send('GET', ctx.wire.path('health'));
  if (health.ok) {
    return Verdict.pass('GET /health answered ${health.status}.');
  }
  if (health.status == 404) {
    return const Verdict.skip(
      'The server has no GET /health (404): RestTransport.health() says '
      'false; SyncEngine never calls it.',
    );
  }
  return Verdict.fail(
    'GET /health answered ${health.statusLine}: RestTransport.health() takes '
    'it for a server that cannot be reached.',
  );
}

Future<Verdict> _auth(CheckContext ctx) async {
  final wire = ctx.wire;
  final pull = wire.collection({
    'updatedSince': epoch,
    'limit': '1',
    'includeDeleted': 'true',
  });
  final unknownToken = 'Bearer ${ctx.fixtures.prefix}not-a-token';
  final none = await wire.send(
    'GET',
    pull,
    headers: wire.headers(authorizationOverride: ''),
  );
  final unknown = await wire.send(
    'GET',
    pull,
    headers: wire.headers(authorizationOverride: unknownToken),
  );
  final id = ctx.fixtures.newId('auth');
  final write = await wire.send(
    'PUT',
    wire.entity(id),
    headers: {
      ...wire.headers(authorizationOverride: unknownToken),
      'X-Idempotency-Key': ctx.fixtures.key(),
    },
    body: jsonEncode({'id': id, ...ctx.fixtures.body()}),
  );
  final stored = await wire.get(id);

  final wrong = <String>[];
  Exchange? decisive;
  for (final (what, exchange) in [
    ('A pull without a token', none),
    ('A pull with an unknown token', unknown),
    ('A PUT with an unknown token', write),
  ]) {
    if (exchange.status == 401) continue;
    decisive ??= exchange;
    wrong.add(switch (exchange.status) {
      403 =>
        '$what answered 403: the client takes a 403 for an error it does not '
            'count, and never renews its sign-in for it',
      final status? when status >= 200 && status < 300 =>
        '$what was accepted (${exchange.status})',
      _ => '$what answered ${exchange.statusLine}',
    });
  }
  if (stored.ok && recordOf(stored.json) != null) {
    wrong.add('the PUT with an unknown token was stored: GET answers it');
    decisive ??= stored;
  }
  if (wrong.isEmpty) {
    return const Verdict.pass(
      'No token, an unknown token on a pull, an unknown token on a PUT: 401 '
      'each, and nothing was stored.',
    );
  }
  return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _create(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final id = fixtures.newId('create');
  final body = fixtures.body();
  final put = await ctx.wire.put(id, {'id': id, ...body}, key: fixtures.key());
  if (!put.ok) {
    return Verdict.fail(
      'PUT of a new record answered ${put.statusLine}.',
      decisive: put,
    );
  }
  final record = recordOf(put.json);
  if (record == null) {
    return Verdict.fail(
      'PUT answered ${put.status} with a body that is not the record '
      '(${put.responseBody.isEmpty ? 'an empty body' : put.statusLine}): the '
      'client takes it for a success without a version and keeps none.',
      decisive: put,
    );
  }
  if (idOf(record) != id) {
    return Verdict.fail(
      'PUT of $id answered a record whose id is ${jsonEncode(idOf(record))}.',
      decisive: put,
    );
  }
  final raw = rawUpdatedAtOf(record);
  final at = parsedTimestamp(raw);
  if (at == null) {
    return Verdict.fail(
      'The record answered has no updated_at the client can read: '
      '${jsonEncode(raw)}.',
      decisive: put,
    );
  }
  final differ = [
    for (final MapEntry(:key, :value) in body.entries)
      if (jsonEncode(record[key]) != jsonEncode(value))
        '$key ${jsonEncode(value)} came back as ${jsonEncode(record[key])}',
  ];
  final pulled = await find(ctx, id, from: at);
  if (pulled == null) {
    return Verdict.fail(
      'PUT answered ${put.status} with the record, but no pull from its '
      'version (${jsonEncode(raw)}) brings it.',
    );
  }
  // Another creation of the same id — a second device, a deterministic id —
  // carries no base either. The contract does not say what becomes of it;
  // the evidence does.
  final again = await ctx.wire.put(id, {
    'id': id,
    ...fixtures.body(),
  }, key: fixtures.key());
  final creation = again.ok
      ? ' A second creation of that id (a PUT without _baseUpdatedAt) was '
            'applied (${again.status}): the last creation wins.'
      : ' A second creation of that id (a PUT without _baseUpdatedAt) '
            'answered ${again.status}: the server refuses a creation over a '
            'live record.';
  return Verdict.pass(
    'PUT of a new id answered ${put.status} with the record (version '
    '${jsonEncode(raw)}), and a pull brings it.'
    '${put.status == 200 ? ' (201 would say it was created; the client takes '
              'either.)' : ''}'
    '${differ.isEmpty ? '' : ' The server changed what it was sent: '
              '${differ.join(', ')}.'}'
    '$creation',
    decisive: put,
  );
}

Future<Verdict> _fetch(CheckContext ctx) async {
  final version = await ctx.fixtures.create('fetch');
  final read = await ctx.wire.get(version.id);
  final unknownId = ctx.fixtures.newId('fetch-unknown');
  final unknown = await ctx.wire.get(unknownId);
  final wrong = <String>[];
  Exchange? decisive;
  final record = read.status == 200 ? recordOf(read.json) : null;
  if (read.status != 200) {
    decisive = read;
    wrong.add(
      'GET of a record the server has answered ${read.statusLine}'
      '${read.status == 404 ? ': dropStuckOperations() would remove the local '
                'row of a record the server keeps' : ''}',
    );
  } else if (record == null || idOf(record) != version.id) {
    decisive = read;
    wrong.add('GET answered 200 with ${read.statusLine}, not the record');
  } else if (!sameInstant(
    parsedTimestamp(rawUpdatedAtOf(record)),
    version.at,
  )) {
    decisive = read;
    wrong.add(
      'GET answered version ${jsonEncode(rawUpdatedAtOf(record))}, the write '
      '${jsonEncode(version.raw)}',
    );
  }
  if (unknown.status != 404) {
    decisive ??= unknown;
    wrong.add(
      'GET of an id nobody used answered ${unknown.statusLine}, not 404'
      '${unknown.ok ? ': dropStuckOperations() would write it over the local '
                'row' : ''}',
    );
  }
  if (wrong.isEmpty) {
    return Verdict.pass(
      'GET answered 200 with the record at the version the write answered; '
      'an unknown id 404.',
      decisive: read,
    );
  }
  return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _encodedId(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final id = fixtures.own('${fixtures.prefix}key a+b:ç');
  final put = await ctx.wire.put(id, {
    'id': id,
    ...fixtures.body(),
  }, key: fixtures.key());
  final path = ctx.wire.entity(id).path;
  final version = Version.from(put, id: id);
  if (version == null) {
    return Verdict.fail(
      'PUT $path (the id ${jsonEncode(id)}, one encoded path segment) '
      'answered ${put.statusLine}.',
      decisive: put,
    );
  }
  final wrong = <String>[];
  Exchange? decisive;
  if (idOf(version.record) != id) {
    decisive = put;
    wrong.add(
      'the PUT answered the id ${jsonEncode(idOf(version.record))}, not '
      '${jsonEncode(id)}',
    );
  }
  final read = await ctx.wire.get(id);
  final readId = recordOf(read.json) == null
      ? null
      : idOf(recordOf(read.json)!);
  if (read.status != 200 || readId != id) {
    decisive ??= read;
    wrong.add(
      'GET $path answered ${read.status == 200 ? 'the id ${jsonEncode(readId)}' : read.statusLine}',
    );
  }
  final pulled = await find(ctx, id, from: version.at);
  if (pulled == null) {
    wrong.add(
      'no pull brings a record with the id ${jsonEncode(id)}'
      '${idOf(version.record) == id ? '' : ' (it is stored under another '
                'id)'}',
    );
  }
  if (wrong.isEmpty) {
    return Verdict.pass(
      'PUT and GET $path, and a pull: the id ${jsonEncode(id)} came back as '
      'it was.',
      decisive: read,
    );
  }
  return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _freshBase(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final first = await fixtures.create('fresh');
  final put = await ctx.wire.put(first.id, {
    'id': first.id,
    ...fixtures.body(),
    '_baseUpdatedAt': first.base,
  }, key: fixtures.key());
  final how = first.raw == first.base
      ? 'the version as the server wrote it, ${jsonEncode(first.base)}'
      : 'the server\'s ${jsonEncode(first.raw)} written back as the client '
            'writes it, ${jsonEncode(first.base)}';
  if (put.ok) {
    final next = Version.from(put, id: first.id);
    if (next == null) {
      return Verdict.fail(
        'The write based on the current version was accepted '
        '(${put.status}), but the answer is not the record: the client '
        'keeps no version of it.',
        decisive: put,
      );
    }
    return Verdict.pass(
      'A PUT with _baseUpdatedAt $how answered ${put.status}: version '
      '${jsonEncode(next.raw)}.',
      decisive: put,
    );
  }
  if (!conflictStatuses.contains(put.status)) {
    return Verdict.fail(
      'A PUT with _baseUpdatedAt $how answered ${put.statusLine}.',
      decisive: put,
    );
  }
  var diagnosis = '';
  if (first.raw is String && first.raw != first.base) {
    final asSent = await ctx.wire.put(first.id, {
      'id': first.id,
      ...fixtures.body(),
      '_baseUpdatedAt': first.raw,
    }, key: fixtures.key());
    if (asSent.ok) {
      diagnosis =
          ' The same write with the server\'s own string '
          '${jsonEncode(first.raw)} was accepted: the server compares the two '
          'as strings. Compare them as points in time.';
    }
  }
  return Verdict.fail(
    'A PUT with _baseUpdatedAt $how — the version the record has — answered '
    '${put.status}: the server took its own current version for another.'
    '$diagnosis',
    decisive: put,
  );
}

Future<Verdict> _staleBase(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final first = await fixtures.create('stale');
  final current = await newer(ctx, first);
  final stale = await ctx.wire.put(first.id, {
    'id': first.id,
    ...fixtures.body(),
    '_baseUpdatedAt': first.base,
  }, key: fixtures.key());
  final unknownBase = clientForm(current.at.add(const Duration(days: 1)));
  final never = await ctx.wire.put(first.id, {
    'id': first.id,
    ...fixtures.body(),
    '_baseUpdatedAt': unknownBase,
  }, key: fixtures.key());
  final after = await find(ctx, first.id, from: current.at);
  final wrong = <String>[];
  Exchange? decisive;

  final conflict = conflictOf(stale);
  if (stale.ok) {
    decisive = stale;
    wrong.add(
      'A PUT based on ${jsonEncode(first.base)}, a version the server no '
      'longer has (it has ${jsonEncode(current.raw)}), was applied '
      '(${stale.status}): it overwrote a change it never saw',
    );
  } else if (!conflictStatuses.contains(stale.status)) {
    decisive = stale;
    wrong.add('A PUT based on an older version answered ${stale.statusLine}');
  } else if (conflict.record == null) {
    decisive = stale;
    wrong.add(
      'The ${stale.status} carries no record (not in "current", '
      '"serverData" or the body): an error of the operation, counted, '
      'until it is stuck',
    );
  } else if (!sameInstant(conflict.at, current.at)) {
    decisive = stale;
    wrong.add(
      'The ${stale.status} carries version '
      '${jsonEncode(rawUpdatedAtOf(conflict.record!))}; the server has '
      '${jsonEncode(current.raw)}: the client resolves against the wrong '
      'version',
    );
  }
  if (never.ok) {
    decisive ??= never;
    wrong.add(
      'A PUT based on ${jsonEncode(unknownBase)}, a version the server never '
      'had, was applied (${never.status})',
    );
  } else if (!conflictStatuses.contains(never.status)) {
    decisive ??= never;
    wrong.add(
      'A PUT based on a version the server never had answered '
      '${never.statusLine}',
    );
  }
  final kept = after == null ? null : parsedTimestamp(rawUpdatedAtOf(after));
  if (!stale.ok && !never.ok && !sameInstant(kept, current.at)) {
    wrong.add(
      'after the refused writes the record is at '
      '${after == null ? 'no version a pull brings' : jsonEncode(rawUpdatedAtOf(after))}, '
      'not ${jsonEncode(current.raw)}',
    );
  }
  if (wrong.isEmpty) {
    return Verdict.pass(
      'Based on the version before: ${stale.status} with the record at the '
      'server\'s version ${jsonEncode(current.raw)}; based on a version the '
      'server never had: ${never.status}. Nothing was applied.',
      decisive: stale,
    );
  }
  return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _force(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final first = await fixtures.create('force');
  final current = await newer(ctx, first);
  final opId = fixtures.key();
  final stale = await ctx.wire.put(first.id, {
    'id': first.id,
    ...fixtures.body(),
    '_baseUpdatedAt': first.base,
  }, key: opId);
  if (!conflictStatuses.contains(stale.status)) {
    return Verdict.skip(
      'The stale write it would resolve was not a conflict '
      '(${stale.statusLine}): see upsert.stale-base.',
      decisive: stale,
    );
  }
  final mark = fixtures.body();
  final body = {'id': first.id, ...mark};
  final encoded = jsonEncode(body);
  final key = '$opId:force:${fingerprint(encoded)}';
  final force = await ctx.wire.put(first.id, body, key: key, force: true);
  final forced = Version.from(force, id: first.id);
  if (forced == null) {
    return Verdict.fail(
      'The force push (X-Force-Update: true, no _baseUpdatedAt, key '
      '"$key") answered ${force.statusLine}'
      '${force.ok ? ', not the record' : ''}.',
      decisive: force,
    );
  }
  final after = await find(ctx, first.id, from: current.at);
  final field = fixtures.variedField;
  if (after == null ||
      (field != null && jsonEncode(after[field]) != jsonEncode(mark[field]))) {
    return Verdict.fail(
      'The force push answered ${force.status}, but the server holds '
      '${valueOf(after, field)} in $field, not ${jsonEncode(mark[field])}.',
      decisive: force,
    );
  }
  return Verdict.pass(
    'After a ${stale.status} under the key "$opId", the force push under '
    '"$key" answered ${force.status} and its body is what the server holds '
    '(version ${jsonEncode(forced.raw)}).',
    decisive: force,
  );
}

Future<Verdict> _unreadableBase(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final version = await fixtures.create('unreadable-base');
  final field = fixtures.variedField;
  final wrong = <String>[];
  Exchange? decisive;
  final answers = <String>[];

  bool refused(Exchange exchange) =>
      exchange.status == 400 || exchange.status == 422;

  String why(Exchange exchange) => switch (exchange.status) {
    final status? when status >= 200 && status < 300 =>
      'was applied ($status), as if no base had been sent',
    409 || 412 || 428 =>
      'answered ${exchange.status}: the client takes it for a conflict, and '
          'its resolution force-pushes the write anyway',
    _ => 'answered ${exchange.statusLine}',
  };

  for (final (label, base) in const [
    ('"not-a-date"', 'not-a-date'),
    ('12345 (a number)', 12345),
  ]) {
    final put = await ctx.wire.put(version.id, {
      'id': version.id,
      ...fixtures.body(),
      '_baseUpdatedAt': base,
    }, key: fixtures.key());
    answers.add('PUT with _baseUpdatedAt $label: ${put.status}');
    if (!refused(put)) {
      decisive ??= put;
      wrong.add('a PUT with _baseUpdatedAt $label ${why(put)}');
    }
  }
  final delete = await ctx.wire.delete(
    version.id,
    base: 'not-a-date',
    key: fixtures.key(),
  );
  answers.add('DELETE ?_baseUpdatedAt=not-a-date: ${delete.status}');
  if (!refused(delete)) {
    decisive ??= delete;
    wrong.add('a DELETE with ?_baseUpdatedAt=not-a-date ${why(delete)}');
  }
  final after = await find(ctx, version.id, from: version.at);
  final kept = parsedTimestamp(after == null ? null : rawUpdatedAtOf(after));
  if (wrong.isEmpty &&
      (!sameInstant(kept, version.at) ||
          rawDeletedAtOf(after ?? const {}) != null)) {
    wrong.add(
      'the record changed although every write was refused: '
      '${valueOf(after, field)} at '
      '${after == null ? 'no version' : jsonEncode(rawUpdatedAtOf(after))}',
    );
  }
  if (wrong.isEmpty) {
    return Verdict.pass(
      '${answers.join('; ')} — refused, and the record is as it was.',
      decisive: delete,
    );
  }
  return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _tombstone(CheckContext ctx) async {
  final version = await ctx.fixtures.create('delete');
  final delete = await ctx.wire.delete(
    version.id,
    base: version.base,
    key: ctx.fixtures.key(),
  );
  if (!delete.ok) {
    return Verdict.fail(
      'DELETE with _baseUpdatedAt ${jsonEncode(version.base)} — the '
      'record\'s version — answered ${delete.statusLine}.',
      decisive: delete,
    );
  }
  // A device that has the record: its cursor stands on the record.
  final fromCursor = await walk(
    ctx,
    since: version.at,
    afterId: version.id,
    limit: 50,
    maxPages: 40,
    enough: (walk) => walk.counts.containsKey(version.id),
  );
  final tombstone = fromCursor.last(version.id);
  if (tombstone != null && rawDeletedAtOf(tombstone) != null) {
    return Verdict.pass(
      'DELETE answered ${delete.status}; a pull from the record\'s last '
      'position brings it with deleted_at '
      '${jsonEncode(rawDeletedAtOf(tombstone))} at version '
      '${jsonEncode(rawUpdatedAtOf(tombstone))}.',
      decisive: delete,
    );
  }
  if (tombstone != null) {
    return Verdict.fail(
      'DELETE answered ${delete.status}, but the record still pages out '
      'without deleted_at: to the other devices it is not deleted.',
      decisive: fromCursor.pages.last.exchange,
    );
  }
  final behind = await find(ctx, version.id, from: version.at);
  if (behind != null && rawDeletedAtOf(behind) != null) {
    return Verdict.fail(
      'DELETE answered ${delete.status} and set deleted_at, but left '
      'updated_at at ${jsonEncode(rawUpdatedAtOf(behind))}: a device whose '
      'cursor is on the record never pulls the tombstone. A delete is a '
      'change: give it a new version.',
      decisive: fromCursor.pages.last.exchange,
    );
  }
  return Verdict.fail(
    'DELETE answered ${delete.status}, and no pull brings the record any '
    'more: it was deleted for good (or includeDeleted=true is ignored). The '
    'other devices never learn of the delete.',
    decisive: fromCursor.pages.last.exchange,
  );
}

Future<Verdict> _deleteStale(CheckContext ctx) async {
  final first = await ctx.fixtures.create('delete-stale');
  final current = await newer(ctx, first);
  final delete = await ctx.wire.delete(
    first.id,
    base: first.base,
    key: ctx.fixtures.key(),
  );
  final after = await find(ctx, first.id, from: current.at);
  final deleted = after == null || rawDeletedAtOf(after) != null;
  if (delete.ok || deleted) {
    return Verdict.fail(
      'DELETE based on ${jsonEncode(first.base)}, a version the server no '
      'longer has (it has ${jsonEncode(current.raw)}), answered '
      '${delete.status}${deleted ? ' and the record is deleted' : ''}: a '
      'change it never saw was thrown away.',
      decisive: delete,
    );
  }
  final conflict = conflictOf(delete);
  if (!conflictStatuses.contains(delete.status)) {
    return Verdict.fail(
      'DELETE based on an older version answered ${delete.statusLine}.',
      decisive: delete,
    );
  }
  if (conflict.record == null) {
    return Verdict.fail(
      'The ${delete.status} carries no record: an error of the operation, '
      'counted, until it is stuck.',
      decisive: delete,
    );
  }
  return Verdict.pass(
    'DELETE based on the version before answered ${delete.status} with the '
    'record at ${jsonEncode(rawUpdatedAtOf(conflict.record!))}; the record is '
    'not deleted.',
    decisive: delete,
  );
}

Future<Verdict> _deleteForce(CheckContext ctx) async {
  final first = await ctx.fixtures.create('delete-force');
  final current = await newer(ctx, first);
  final opId = ctx.fixtures.key();
  final stale = await ctx.wire.delete(first.id, base: first.base, key: opId);
  if (!conflictStatuses.contains(stale.status)) {
    return Verdict.skip(
      'The stale delete it would resolve was not a conflict '
      '(${stale.statusLine}): see delete.stale-base.',
      decisive: stale,
    );
  }
  final key = '$opId:force:${fingerprint('')}';
  final force = await ctx.wire.delete(first.id, key: key, force: true);
  if (!force.ok) {
    return Verdict.fail(
      'The force delete (X-Force-Delete: true, no _baseUpdatedAt, key '
      '"$key") answered ${force.statusLine}.',
      decisive: force,
    );
  }
  final after = await find(ctx, first.id, from: current.at);
  if (after == null || rawDeletedAtOf(after) == null) {
    return Verdict.fail(
      'The force delete answered ${force.status}, but '
      '${after == null ? 'no pull brings a tombstone' : 'the record pages out without deleted_at'}.',
      decisive: force,
    );
  }
  return Verdict.pass(
    'After a ${stale.status}, the force delete under "$key" answered '
    '${force.status}, and the record pages out as a tombstone.',
    decisive: force,
  );
}

Future<Verdict> _deleteMissing(CheckContext ctx) async {
  final id = ctx.fixtures.newId('never-written');
  final delete = await ctx.wire.delete(id, key: ctx.fixtures.key());
  if (delete.ok || delete.status == 404) {
    return Verdict.pass(
      'DELETE of an id nobody used answered ${delete.status}: done, for the '
      'client.',
      decisive: delete,
    );
  }
  return Verdict.fail(
    'DELETE of an id nobody used answered ${delete.statusLine}'
    '${delete.status == 410 ? ': a 410 is an error the client counts — the '
              'delete is retried until it is stuck. Answer 404 (or 2xx)' : ''}.',
    decisive: delete,
  );
}
