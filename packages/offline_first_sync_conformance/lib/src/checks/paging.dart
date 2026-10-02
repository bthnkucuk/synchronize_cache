import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// `paging.*`: `GET /<kind>` — the page, the position, the walk, tombstones.
const pagingChecks = <Check>[
  Check(
    id: 'paging.shape',
    group: 'paging',
    layer: Layer.http,
    title: 'A page: items with id and updated_at, a token or null',
    contract:
        '`items` — array of JSON objects. Each object must contain `id` and '
        '`updated_at` (or `updatedAt`). `nextPageToken` — string for '
        'requesting the next page. `null` if this is the last page.',
    section: 'Pull: Fetching Data',
    why:
        'A page the client cannot read fails the pull of the kind, at the '
        'same place, on every sync: nothing more of the kind arrives.',
    tier: Tier.nothingSyncs,
    run: _shape,
  ),
  Check(
    id: 'paging.position',
    group: 'paging',
    layer: Layer.http,
    title: 'updatedSince is inclusive; with afterId, strictly after',
    contract:
        '`updatedSince` … Return records where `updated_at >= value`. With '
        '`afterId`: the records after `(updatedSince, afterId)` in '
        '`(updated_at, id)` order.',
    section: 'Pull: Fetching Data / Pagination',
    why:
        'The client says where it is with updatedSince and afterId: a server '
        'that reads them otherwise serves the last row again (and a page of '
        'ties never moves), or skips the rows of the same millisecond.',
    tier: Tier.dataLoss,
    run: _position,
  ),
  Check(
    id: 'paging.same-ms',
    group: 'paging',
    layer: Layer.http,
    title: 'Rows that share a version all arrive, 2 a page',
    contract:
        'Serve every page from `(updatedSince, afterId)` — the records after '
        'that position — and treat `pageToken` as optional.',
    section: 'Pagination (Cursor-Based)',
    why:
        'Rows written in the same millisecond as the last row of a page are '
        'skipped for good: the cursor moves past them, and no later pull '
        'brings them.',
    tier: Tier.dataLoss,
    run: _sameMs,
  ),
  Check(
    id: 'paging.walk',
    group: 'paging',
    layer: Layer.http,
    title: 'The client\'s walk: every row once, in order, to the end',
    contract:
        '**Next page:** `updatedSince` = that record\'s `updated_at`, '
        '`afterId` = its `id`, and the `nextPageToken` it got — all three '
        'together. … A token that counts records from the first request, an '
        'offset, skips records.',
    section: 'Pagination (Cursor-Based)',
    why:
        'Rows a walk skips never reach the device; a walk that does not end '
        'or does not move pulls the same page for ever.',
    tier: Tier.nothingSyncs,
    run: _walk,
  ),
  Check(
    id: 'paging.tombstones',
    group: 'paging',
    layer: Layer.http,
    title: 'includeDeleted=true carries tombstones, false leaves them out',
    contract:
        'When `includeDeleted=true` — return **all** records, including those '
        'where `deleted_at IS NOT NULL`. When `includeDeleted=false` — return '
        'only records where `deleted_at IS NULL`.',
    section: 'Soft Delete',
    why:
        'If your list endpoint ignores includeDeleted and never returns '
        'deleted records, a delete made on one device never reaches the '
        'user\'s other devices.',
    tier: Tier.dataLoss,
    run: _tombstones,
  ),
];

Future<Verdict> _shape(CheckContext ctx) async {
  await ctx.fixtures.create('shape');
  final pull = await ctx.wire.pull(since: epoch, limit: 5);
  final page = Page.read(pull);
  if (page.problem != null) {
    return Verdict.fail(
      'GET /${ctx.options.kind} from the epoch ${page.problem}.',
      decisive: pull,
    );
  }
  final items = pull.object!['items'];
  if (items == null) {
    return Verdict.fail(
      'The page has no "items" array (keys: '
      '${pull.object!.keys.join(', ')}).',
      decisive: pull,
    );
  }
  if (page.items.isEmpty) {
    return Verdict.fail(
      'The first page from the epoch is empty, though the kit has just '
      'written a record.',
      decisive: pull,
    );
  }
  final wrong = <String>[];
  for (final item in page.items) {
    final id = idOf(item);
    final raw = rawUpdatedAtOf(item);
    if (id == null) {
      wrong.add('an item has no id: ${jsonEncode(item)}');
    } else if (raw == null) {
      wrong.add('$id has no updated_at (nor updatedAt)');
    } else if (parsedTimestamp(raw) == null) {
      wrong.add('$id has updated_at ${jsonEncode(raw)}, which is no time');
    }
  }
  if (page.items.length > 5) {
    wrong.add('limit=5 answered ${page.items.length} items');
  }
  if (wrong.isNotEmpty) {
    return Verdict.fail('${wrong.join('; ')}.', decisive: pull);
  }
  return Verdict.pass(
    'GET /${ctx.options.kind}?updatedSince=$epoch&limit=5: ${page.items.length} '
    'item(s), each with an id and an updated_at; nextPageToken '
    '${page.next == null ? 'null' : jsonEncode(page.next)}.',
    decisive: pull,
  );
}

Future<Verdict> _position(CheckContext ctx) async {
  final a = await ctx.fixtures.create('position');
  final b = await ctx.fixtures.create('position');
  final inclusive = Page.read(await ctx.wire.pull(since: a.base, limit: 50));
  final afterA = Page.read(
    await ctx.wire.pull(since: a.base, afterId: a.id, limit: 50),
  );
  final afterB = Page.read(
    await ctx.wire.pull(since: b.base, afterId: b.id, limit: 50),
  );
  for (final page in [inclusive, afterA, afterB]) {
    if (page.problem != null) {
      return Verdict.fail('A pull ${page.problem}.', decisive: page.exchange);
    }
  }
  final wrong = <String>[];
  Exchange? decisive;
  if (!inclusive.ids.contains(a.id)) {
    decisive = inclusive.exchange;
    wrong.add(
      'updatedSince=${a.base} without afterId left out ${a.id}, whose '
      'updated_at is that very time: updatedSince alone is ">=", not ">"',
    );
  }
  if (afterA.ids.contains(a.id)) {
    decisive ??= afterA.exchange;
    wrong.add(
      'updatedSince=${a.base}&afterId=${a.id} served ${a.id} again: with '
      'afterId the page starts after that record',
    );
  }
  if (!afterA.ids.contains(b.id) && afterA.items.length < 50) {
    decisive ??= afterA.exchange;
    wrong.add(
      'updatedSince=${a.base}&afterId=${a.id} left out ${b.id}, written after '
      '${a.id}${sameInstant(a.at, b.at) ? ' in the same millisecond, with a '
                'greater id' : ''}',
    );
  }
  if (afterB.ids.contains(b.id)) {
    decisive ??= afterB.exchange;
    wrong.add('updatedSince=${b.base}&afterId=${b.id} served ${b.id} again');
  }
  if (wrong.isNotEmpty) {
    return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
  }
  return Verdict.pass(
    'From a record\'s own updated_at without afterId the record is served; '
    'with its id as afterId it is not, and the record written after it is'
    '${sameInstant(a.at, b.at) ? ' (the two share a millisecond)' : ''}.',
    decisive: afterA.exchange,
  );
}

Future<Verdict> _sameMs(CheckContext ctx) async {
  const count = 12;
  final written = await Future.wait([
    for (var i = 0; i < count; i++) ctx.fixtures.create('tie'),
  ]);
  final batch = <Version>[];
  if (await ctx.batchSupport() == BatchSupport.served) {
    // A server that stamps a transaction once gives the operations of one
    // batch one version.
    final ids = [for (var i = 0; i < 6; i++) ctx.fixtures.newId('tie')];
    final answer = await ctx.wire.batch([
      for (final id in ids)
        {
          'opId': ctx.fixtures.key(),
          'kind': ctx.options.kind,
          'id': id,
          'type': 'upsert',
          'payload': {'id': id, ...ctx.fixtures.body()},
        },
    ]);
    final results = answer.object?['results'];
    if (results is List) {
      for (final result in results) {
        final data = result is Map<String, Object?>
            ? recordOf(result['data'])
            : null;
        final at = data == null ? null : parsedTimestamp(rawUpdatedAtOf(data));
        final id = data == null ? null : idOf(data);
        if (at != null && id != null) {
          batch.add(
            Version(
              id: id,
              raw: rawUpdatedAtOf(data!)!,
              at: at,
              record: data,
              exchange: answer,
            ),
          );
        }
      }
    }
  }
  final rows = [...written, ...batch];
  final byInstant = <int, List<Version>>{};
  for (final row in rows) {
    (byInstant[row.at.microsecondsSinceEpoch] ??= []).add(row);
  }
  final tied = [
    for (final group in byInstant.values)
      if (group.length > 1) ...group,
  ];
  if (tied.isEmpty) {
    return Verdict.skip(
      'None of the ${rows.length} records written at once shared a version '
      'with another: the rule cannot be seen on this server, which stamps '
      'every write apart.',
    );
  }
  tied.sort((x, y) => x.at.compareTo(y.at));
  final wanted = {for (final row in tied) row.id};
  final result = await walk(
    ctx,
    since: tied.first.at.subtract(const Duration(milliseconds: 1)),
    limit: 2,
    maxPages: 200,
    enough: (walk) => wanted.every(walk.counts.containsKey),
  );
  final counts = result.counts;
  final missing = [
    for (final id in wanted)
      if (!counts.containsKey(id)) id,
  ];
  final repeated = [
    for (final id in wanted)
      if ((counts[id] ?? 0) > 1) id,
  ];
  final evidence =
      '${rows.length} records written at once: ${tied.length} share a '
      'version with another (${byInstant.values.where((g) => g.length > 1).length} '
      'version(s)). Paged 2 at a time from just before them: '
      '${result.pages.length} page(s), the walk ended ${result.end.name}.';
  if (result.failure != null) {
    return Verdict.fail(
      '$evidence A page ${result.failure!.problem}.',
      decisive: result.failure!.exchange,
    );
  }
  if (missing.isEmpty && repeated.isEmpty) {
    return Verdict.pass('$evidence Every one of them came once.');
  }
  return Verdict.fail(
    '$evidence'
    '${missing.isEmpty ? '' : ' Never served: ${missing.join(', ')} — the rows '
              'of the millisecond the last row of a page had, skipped.'}'
    '${repeated.isEmpty ? '' : ' Served again: ${repeated.join(', ')} — '
              'afterId is not honoured.'}'
    '${result.end == WalkEnd.stuck ? ' The walk stopped at a full page that '
              'did not move the cursor.' : ''}',
    decisive: result.pages.last.exchange,
  );
}

Future<Verdict> _walk(CheckContext ctx) async {
  const rows = 7;
  const limit = 3;
  final written = <Version>[];
  for (var i = 0; i < rows; i++) {
    written.add(await ctx.fixtures.create('walk'));
  }
  final wanted = {for (final row in written) row.id};
  final result = await walk(
    ctx,
    since: written.first.at.subtract(const Duration(milliseconds: 1)),
    limit: limit,
    maxPages: 100,
  );
  final wrong = <String>[];
  Exchange? decisive;
  if (result.failure != null) {
    return Verdict.fail(
      'Page ${result.pages.length} ${result.failure!.problem}.',
      decisive: result.failure!.exchange,
    );
  }
  for (final (index, page) in result.pages.indexed) {
    if (page.items.length > limit) {
      decisive ??= page.exchange;
      wrong.add(
        'page ${index + 1} has ${page.items.length} rows for limit=$limit',
      );
    }
  }
  final counts = result.counts;
  final missing = [
    for (final id in wanted)
      if (!counts.containsKey(id)) id,
  ];
  final repeated = [
    for (final id in wanted)
      if ((counts[id] ?? 0) > 1) '$id (${counts[id]} times)',
  ];
  if (missing.isNotEmpty) {
    decisive ??= result.pages.last.exchange;
    wrong.add('never served: ${missing.join(', ')}');
  }
  if (repeated.isNotEmpty) {
    wrong.add('served more than once: ${repeated.join(', ')}');
  }
  (DateTime, String)? previous;
  for (final item in result.items) {
    final position = positionOf(item);
    if (position == null) continue;
    if (previous != null) {
      final (at, id) = position;
      final (beforeAt, beforeId) = previous;
      final ours = wanted.contains(id) && wanted.contains(beforeId);
      if (at.isBefore(beforeAt) ||
          (ours &&
              at.isAtSameMomentAs(beforeAt) &&
              id.compareTo(beforeId) < 0)) {
        wrong.add(
          '$id (${clientForm(at)}) came after $beforeId (${clientForm(beforeAt)}): '
          'not in (updated_at, id) order',
        );
        break;
      }
    }
    previous = position;
  }
  switch (result.end) {
    case WalkEnd.stuck:
      decisive ??= result.pages.last.exchange;
      wrong.add(
        'the walk stopped at a page that did not move the cursor (or a token '
        'that repeated)',
      );
    case WalkEnd.tooLong:
      wrong.add('the walk did not end within ${result.pages.length} pages');
    case WalkEnd.done || WalkEnd.enough || WalkEnd.failed:
      break;
  }
  final tokens = result.pages.where((page) => page.next != null).length;
  final evidence =
      '$rows records paged $limit at a time from just before the first: '
      '${result.pages.length} page(s), $tokens with a nextPageToken, '
      '${result.items.length} row(s) in all.';
  if (wrong.isEmpty) {
    return Verdict.pass(
      '$evidence Each of the $rows came once, in (updated_at, id) order, and '
      'the walk ended on a short page without a token.',
      decisive: result.pages.length > 1 ? result.pages[1].exchange : null,
    );
  }
  return Verdict.fail('$evidence ${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _tombstones(CheckContext ctx) async {
  final version = await ctx.fixtures.create('tombstone');
  final delete = await ctx.wire.delete(
    version.id,
    base: version.base,
    key: ctx.fixtures.key(),
  );
  if (!delete.ok) {
    throw SetupFailure(
      'the DELETE of its record answered ${delete.statusLine} '
      '(delete.tombstone)',
      delete,
    );
  }
  final withDeleted = await find(ctx, version.id, from: version.at);
  final withoutDeleted = await find(
    ctx,
    version.id,
    from: version.at,
    includeDeleted: false,
  );
  final shown = ctx.wire.exchanges.last;
  if (withDeleted == null || rawDeletedAtOf(withDeleted) == null) {
    return Verdict.fail(
      'includeDeleted=true: ${withDeleted == null ? 'no page brings the '
                'deleted record' : 'the deleted record comes without '
                'deleted_at'}.',
    );
  }
  if (withoutDeleted != null) {
    return Verdict.fail(
      'includeDeleted=true carries the tombstone, but includeDeleted=false '
      'carries it too (deleted_at ${jsonEncode(rawDeletedAtOf(withoutDeleted))}). '
      'SyncEngine always asks for tombstones; a client that asks without them '
      'gets the deleted record.',
      decisive: shown,
      tier: Tier.optional,
    );
  }
  return Verdict.pass(
    'includeDeleted=true brings the deleted record with deleted_at '
    '${jsonEncode(rawDeletedAtOf(withDeleted))}; includeDeleted=false leaves '
    'it out.',
    decisive: shown,
  );
}
