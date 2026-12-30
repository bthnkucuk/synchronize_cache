import 'dart:collection';
import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// The client's first `updatedSince`.
const epoch = '1970-01-01T00:00:00.000Z';

/// The statuses the client reads as a conflict.
const conflictStatuses = {409, 412, 428};

/// The empty pages in a row the client follows a token past.
const maxEmptyPages = 32;

/// One page of a pull, read as the client reads it.
final class Page {
  Page._(this.exchange, this.items, this.next, this.problem);

  /// [exchange] read as a page: `{"items": [{…}], "nextPageToken": …}`.
  factory Page.read(Exchange exchange) {
    if (!exchange.ok) {
      return Page._(
        exchange,
        const [],
        null,
        'answered ${exchange.statusLine}',
      );
    }
    final body = exchange.object;
    if (body == null) {
      return Page._(
        exchange,
        const [],
        null,
        'answered a body that is not a JSON object: ${exchange.statusLine}',
      );
    }
    final items = body['items'];
    if (items != null && items is! List) {
      return Page._(exchange, const [], null, '"items" is not an array');
    }
    final records = <Map<String, Object?>>[];
    for (final (index, item) in (items as List? ?? const []).indexed) {
      if (item is! Map<String, Object?>) {
        return Page._(
          exchange,
          records,
          null,
          'item $index of "items" is not a JSON object: ${jsonEncode(item)}',
        );
      }
      records.add(item);
    }
    final next = body['nextPageToken'];
    if (next != null && next is! String) {
      return Page._(
        exchange,
        records,
        null,
        '"nextPageToken" is ${jsonEncode(next)}, not a string or null: the '
        'contract defines it as a string or null',
      );
    }
    return Page._(exchange, records, next as String?, null);
  }

  final Exchange exchange;
  final List<Map<String, Object?>> items;
  final String? next;

  /// What makes the answer something the client cannot page with.
  final String? problem;

  List<String?> get ids => [for (final item in items) idOf(item)];
}

/// Where a pulled record is in `(updated_at, id)` order, or null when it
/// does not say.
(DateTime, String)? positionOf(Map<String, Object?> record) {
  final at = parsedTimestamp(rawUpdatedAtOf(record));
  final id = idOf(record);
  return at == null || id == null ? null : (at, id);
}

/// How a [walk] ended.
enum WalkEnd {
  /// A page shorter than the limit and no token: the client stops there.
  done,

  /// The caller saw what it was looking for.
  enough,

  /// A full page that did not move the cursor and named no next page, or a
  /// token that repeated: the client stops there, and pulls the rest — if
  /// ever — at a later sync.
  stuck,

  /// An answer the client cannot page with.
  failed,

  /// More pages than the walk would take.
  tooLong,
}

/// A walk through pages the way the client walks.
final class Walk {
  final List<Page> pages = [];
  final List<Map<String, Object?>> _items = [];
  final Map<String, int> _counts = {};

  /// Every record of every page, in order.
  late final List<Map<String, Object?>> items = UnmodifiableListView(_items);

  /// How many times each id came.
  late final Map<String, int> counts = UnmodifiableMapView(_counts);

  WalkEnd end = WalkEnd.tooLong;

  /// The cursor the walk ended on.
  (DateTime, String)? cursor;

  /// The page that ended a failed walk.
  Page? get failure => end == WalkEnd.failed ? pages.last : null;

  /// Appends [records] from a pulled page, updating [counts] incrementally.
  void addItems(Iterable<Map<String, Object?>> records) {
    for (final item in records) {
      _items.add(item);
      final id = idOf(item);
      if (id != null) _counts[id] = (_counts[id] ?? 0) + 1;
    }
  }

  /// The last record pulled with [id], or null.
  Map<String, Object?>? last(String id) {
    for (final item in _items.reversed) {
      if (idOf(item) == id) return item;
    }
    return null;
  }
}

/// Pages from [since] (and [afterId]) exactly as the client pages: each next
/// request carries the last record's `updated_at` and id and the token it
/// got; a page with no records but a token is followed (at most
/// [maxEmptyPages] in a row, never a token that repeats); it ends after a
/// page shorter than [limit] without a token, or a full one that neither
/// moved the cursor nor named a next page. [enough] ends it early.
Future<Walk> walk(
  CheckContext ctx, {
  required DateTime since,
  String? afterId,
  int limit = 3,
  int maxPages = 100,
  bool includeDeleted = true,
  bool Function(Walk walk)? enough,
}) async {
  final result = Walk();
  var at = since;
  var after = afterId;
  String? token;
  var emptyPages = 0;
  while (result.pages.length < maxPages) {
    final page = Page.read(
      await ctx.wire.pull(
        since: clientForm(at),
        afterId: after,
        pageToken: token,
        limit: limit,
        includeDeleted: includeDeleted,
      ),
    );
    result.pages.add(page);
    if (page.problem != null) {
      result.end = WalkEnd.failed;
      return result;
    }
    if (page.items.isEmpty) {
      final next = page.next;
      emptyPages++;
      if (next == null) {
        result.end = WalkEnd.done;
        return result;
      }
      if (next == token || emptyPages > maxEmptyPages) {
        result.end = WalkEnd.stuck;
        return result;
      }
      token = next;
      continue;
    }
    emptyPages = 0;
    result.addItems(page.items);
    final position = positionOf(page.items.last);
    if (position == null) {
      result.end = WalkEnd.failed;
      return result;
    }
    final (nextAt, nextAfter) = position;
    final moved = !nextAt.isAtSameMomentAs(at) || nextAfter != after;
    at = nextAt;
    after = nextAfter;
    result.cursor = position;
    token = page.next;
    if (enough != null && enough(result)) {
      result.end = WalkEnd.enough;
      return result;
    }
    if (token == null && page.items.length < limit) {
      result.end = WalkEnd.done;
      return result;
    }
    if (token == null && !moved) {
      result.end = WalkEnd.stuck;
      return result;
    }
  }
  result.end = WalkEnd.tooLong;
  return result;
}

/// The record [id] as the server pages it now — tombstones included —
/// looked for from just before [from], or null when no page brings it.
Future<Map<String, Object?>?> find(
  CheckContext ctx,
  String id, {
  required DateTime from,
  bool includeDeleted = true,
}) async {
  final found = await walk(
    ctx,
    since: from.subtract(const Duration(milliseconds: 1)),
    limit: 100,
    maxPages: 50,
    includeDeleted: includeDeleted,
    enough: (walk) => walk.counts.containsKey(id),
  );
  return found.last(id);
}

/// A new record of the kit's and where the server pages it — from the
/// write's answer, or, when the answer carries no version, from a walk
/// from the epoch (at most 5,000 rows). The real client's checks start
/// their engine's cursor there.
Future<Version> anchor(CheckContext ctx) async {
  final id = ctx.fixtures.newId('client-anchor');
  final put = await ctx.wire.put(id, {
    'id': id,
    ...ctx.fixtures.body(),
  }, key: ctx.fixtures.key());
  final version = Version.from(put, id: id);
  if (version != null) return version;
  if (!put.ok) {
    throw SetupFailure('PUT of a new record answered ${put.statusLine}', put);
  }
  final found = await walk(
    ctx,
    since: DateTime.utc(1970),
    limit: 100,
    maxPages: 50,
    enough: (walk) => walk.counts.containsKey(id),
  );
  final record = found.last(id);
  final raw = record == null ? null : rawUpdatedAtOf(record);
  final at = parsedTimestamp(raw);
  if (record == null || raw == null || at == null) {
    throw SetupFailure(
      'the record it wrote ($id) is in no page of the first 5,000 rows',
      put,
    );
  }
  return Version(
    id: id,
    raw: raw,
    at: at,
    record: record,
    exchange: found.pages.last.exchange,
  );
}

/// [version]'s record written again until its version is later than
/// [version]'s — the checks of a stale base need two versions that differ.
Future<Version> newer(CheckContext ctx, Version version, {int? n}) async {
  for (var attempt = 0; attempt < 5; attempt++) {
    final next = await ctx.fixtures.update(version, n: n);
    if (next.at.isAfter(version.at)) return next;
    version = next;
    await Future<void>.delayed(const Duration(milliseconds: 3));
  }
  throw SetupFailure(
    'five writes of ${version.id} got no version later than '
    '${version.raw} (timestamps.versions)',
    version.exchange,
  );
}

/// The server's record in a conflict answer, and its version, when the
/// answer is one the client reads as a conflict.
({Map<String, Object?>? record, DateTime? at}) conflictOf(Exchange exchange) {
  if (!conflictStatuses.contains(exchange.status)) {
    return (record: null, at: null);
  }
  final record = conflictRecordOf(exchange.object);
  return (
    record: record,
    at: record == null ? null : parsedTimestamp(rawUpdatedAtOf(record)),
  );
}

/// FNV-1a (32 bit) of [text]'s UTF-8 bytes, as 8 hex digits — the
/// fingerprint of a force push's key, `{opId}:force:{fingerprint}`, as
/// RestTransport computes it.
String fingerprint(String text) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(text)) {
    hash ^= byte;
    hash = (((hash << 24) & 0xffffffff) + hash * 403) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// The value of [record]'s [field], for the evidence.
String valueOf(Map<String, Object?>? record, String? field) {
  if (record == null) return 'no record';
  if (field == null) return 'a record';
  return jsonEncode(record[field]);
}

/// Whether [a] and [b] are the same point in time.
bool sameInstant(DateTime? a, DateTime? b) =>
    a != null && b != null && a.isAtSameMomentAs(b);
