import 'dart:async';
import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// `device.id` and `timestamps.*`: who wrote a version, and the versions
/// themselves.
const timestampChecks = <Check>[
  Check(
    id: 'device.id',
    group: 'device',
    layer: Layer.http,
    title: 'X-Device-Id comes back as device_id',
    contract:
        'An app that wants the server to know … adds a header with a client of '
        'its own: `request.headers[\'X-Device-Id\'] = deviceId;` … The example '
        'backend keeps it as the record\'s `device_id`.',
    section: 'RestTransport Configuration — Naming the Device',
    why:
        'An app cannot show which device changed a record, nor skip the wake '
        'of its own write.',
    tier: Tier.optional,
    run: _device,
  ),
  Check(
    id: 'timestamps.format',
    group: 'timestamps',
    layer: Layer.http,
    title: 'Every updated_at and deleted_at is an ISO 8601 time with a zone',
    contract:
        '`_baseUpdatedAt` is the `updated_at` the client last received, but '
        'not in the form you sent it: the client parses every timestamp and '
        'writes it back the way Dart writes a UTC time.',
    section: 'Comparing Versions',
    why:
        'A version the client cannot parse stops the pull of the kind; a time '
        'without a zone is read as UTC, and a server that writes its local '
        'time moves every cursor by its offset.',
    tier: Tier.stuck,
    run: _format,
  ),
  Check(
    id: 'timestamps.precision',
    group: 'timestamps',
    layer: Layer.http,
    title: 'Versions a browser can echo back: milliseconds',
    contract:
        'If web clients talk to your API, generate `updated_at` with '
        'millisecond precision (or compare at millisecond precision); '
        'otherwise no web client can ever echo a version back and each of its '
        'edits is a conflict.',
    section: 'Push: Creating/Updating a Single Entity',
    why:
        'Every edit a browser client makes is a conflict: JavaScript\'s Date '
        'keeps milliseconds, and the base it sends back is never the server\'s '
        'version.',
    tier: Tier.stuck,
    run: _precision,
  ),
  Check(
    id: 'timestamps.versions',
    group: 'timestamps',
    layer: Layer.http,
    title: 'Each write of a record gets a later version, to the millisecond',
    contract:
        'The server compares it with the current `updated_at` of the record to '
        'detect conflicts — two versions with one `updated_at` are one version '
        'to that check.',
    section: 'Push / Server-Side Conflicts',
    why:
        'When two writes of a record share an updated_at — the same '
        'millisecond, or a server that keeps whole seconds — a device that '
        'edited the first overwrites the second without a conflict, and a '
        'device whose cursor is on that version never pulls the second.',
    tier: Tier.dataLoss,
    run: _versions,
  ),
  Check(
    id: 'timestamps.commit-order',
    group: 'timestamps',
    layer: Layer.http,
    title: 'Writes landing while a client pages never land behind it',
    contract:
        'A position the client has passed is never asked for again, so a '
        'record must not land behind it: give it its `updated_at` from one '
        'clock when the write commits.',
    section: 'Pagination (Cursor-Based)',
    why:
        'A write that commits after a client paged past its updated_at is '
        'never pulled by that client — until the record changes again, or a '
        'full resync.',
    tier: Tier.dataLoss,
    run: _commitOrder,
  ),
];

Future<Verdict> _device(CheckContext ctx) async {
  final device = ctx.options.device;
  final version = await ctx.fixtures.create('device');
  final pulled = await find(ctx, version.id, from: version.at);
  Object? deviceOf(Map<String, Object?>? record) =>
      record?['device_id'] ?? record?['deviceId'];
  bool keeps(Map<String, Object?>? record) =>
      record != null &&
      (record.containsKey('device_id') || record.containsKey('deviceId'));
  if (!keeps(version.record) && !keeps(pulled)) {
    return Verdict.skip(
      'The record carries no device_id (nor deviceId): the server does not '
      'keep the device a write came from. Optional; the example backend '
      'keeps X-Device-Id as device_id.',
      decisive: version.exchange,
    );
  }
  final answered = deviceOf(version.record);
  final paged = deviceOf(pulled);
  if (answered == device && paged == device) {
    return Verdict.pass(
      'A write with X-Device-Id: $device answered device_id "$device", and a '
      'pull says the same.',
      decisive: version.exchange,
    );
  }
  return Verdict.fail(
    'A write with X-Device-Id: $device: the answer says device_id '
    '${jsonEncode(answered)}, a pull ${jsonEncode(paged)}.',
    decisive: version.exchange,
  );
}

const _timestampFields = {
  ...SyncFields.updatedAtFields,
  ...SyncFields.deletedAtFields,
};

/// Every `updated_at` / `deleted_at` (either case) in [value].
void _timestampsIn(Object? value, List<Object?> into) {
  if (value is Map<String, Object?>) {
    for (final MapEntry(:key, :value) in value.entries) {
      if (_timestampFields.contains(key)) {
        if (value != null) into.add(value);
      } else {
        _timestampsIn(value, into);
      }
    }
  } else if (value is List) {
    for (final item in value) {
      _timestampsIn(item, into);
    }
  }
}

final _zoned = RegExp(r'([Zz]|[+-]\d\d(:?\d\d)?)$');

/// `2026-10-02T10:00:00.123Z` → `dddd-dd-ddTdd:dd:dd.dddZ`: the form, for
/// the evidence.
String _shape(String raw) => raw.replaceAll(RegExp(r'\d'), 'd');

Future<Verdict> _format(CheckContext ctx) async {
  final from = ctx.wire.exchanges.length;
  final id = ctx.fixtures.newId('format');
  final put = await ctx.wire.put(id, {
    'id': id,
    ...ctx.fixtures.body(),
  }, key: ctx.fixtures.key());
  if (!put.ok) {
    throw SetupFailure('PUT of a new record answered ${put.statusLine}', put);
  }
  final first = Version.from(put, id: id);
  if (first != null) {
    // More forms to see — an update's, a tombstone's — when the server
    // takes them; this check is about the forms, not the writes.
    try {
      final second = await newer(ctx, first);
      final delete = await ctx.wire.delete(
        second.id,
        base: second.base,
        key: ctx.fixtures.key(),
      );
      if (delete.ok) await find(ctx, second.id, from: second.at);
    } on SetupFailure {
      // The first record's forms are enough.
    }
  }
  final seen = <Object?>[];
  for (final exchange in ctx.wire.exchanges) {
    _timestampsIn(exchange.json, seen);
  }
  final wrong = <String>[];
  final shapes = <String, String>{};
  var zoneless = 0;
  var integers = 0;
  for (final raw in seen) {
    if (raw is int && parsedTimestamp(raw) != null) {
      integers++;
      // Milliseconds since the epoch: the client reads an integer so (core
      // 0.3.0), though it writes every version back as ISO 8601 text.
      shapes.putIfAbsent('milliseconds since the epoch', () => '$raw');
      continue;
    }
    if (raw is! String) {
      wrong.add(
        '${jsonEncode(raw)} is not a text: the client reads ISO 8601 text, '
        'or an integer as milliseconds since the epoch',
      );
      continue;
    }
    if (parsedTimestamp(raw) == null) {
      wrong.add('${jsonEncode(raw)} is no time the client can parse');
      continue;
    }
    shapes.putIfAbsent(_shape(raw), () => raw);
    if (!_zoned.hasMatch(raw)) zoneless++;
  }
  final fresh = first?.raw;
  if (first != null && fresh is String && !_zoned.hasMatch(fresh)) {
    final date = httpDate(put.header('date') ?? '');
    final off = date == null ? null : first.at.difference(date);
    if (off != null && off.abs() > const Duration(minutes: 5)) {
      wrong.add(
        'the record written just now has updated_at ${jsonEncode(fresh)}, no '
        'zone: the client reads it as UTC, ${off.inMinutes} minutes off the '
        'answer\'s Date (${put.header('date')}) — the server writes its local '
        'time',
      );
    }
  }
  final summary =
      '${seen.length} timestamps in the answers of this check and the '
      '${from == 0 ? 'none' : from} before it; their forms: '
      '${shapes.values.take(4).map(jsonEncode).join(', ')}';
  if (wrong.isNotEmpty) {
    return Verdict.fail(
      '$summary. ${wrong.toSet().take(5).join('; ')}.',
      decisive: put,
    );
  }
  if (zoneless > 0) {
    return Verdict.pass(
      '$summary. $zoneless of them carry no zone: the client reads them as '
      'UTC, which they are (the fresh one matches the answer\'s Date) — say '
      'it with a Z.',
      decisive: put,
    );
  }
  if (integers > 0) {
    return Verdict.pass(
      '$summary. $integers of them are integers: milliseconds since the '
      'epoch, which the client reads — and writes back as ISO 8601 text, the '
      'documented form.',
      decisive: put,
    );
  }
  return Verdict.pass(
    '$summary — each parses, with Z or an offset.',
    decisive: put,
  );
}

/// The digits after the second's point in [raw].
int _fractionDigits(String raw) =>
    RegExp(r'\.(\d+)').firstMatch(raw)?.group(1)?.length ?? 0;

Future<Verdict> _precision(CheckContext ctx) async {
  final version = await ctx.fixtures.create('precision');
  final raw = version.raw;
  if (raw is! String) {
    return Verdict.skip(
      'updated_at is ${jsonEncode(raw)}, not a text (timestamps.format).',
      decisive: version.exchange,
    );
  }
  final digits = _fractionDigits(raw);
  if (digits <= 3 && version.at.microsecond == 0) {
    return Verdict.pass(
      'Versions carry milliseconds (${jsonEncode(raw)}): a browser echoes '
      'them back unchanged.',
      decisive: version.exchange,
    );
  }
  final browserBase = clientForm(
    DateTime.fromMillisecondsSinceEpoch(
      version.at.millisecondsSinceEpoch,
      isUtc: true,
    ),
  );
  final put = await ctx.wire.put(version.id, {
    'id': version.id,
    ...ctx.fixtures.body(),
    '_baseUpdatedAt': browserBase,
  }, key: ctx.fixtures.key());
  final vm = digits > 6
      ? ' Dart keeps 6 digits: a VM client sends ${jsonEncode(version.base)} '
            '(upsert.fresh-base).'
      : '';
  if (put.ok) {
    return Verdict.pass(
      'Versions carry $digits fraction digits (${jsonEncode(raw)}), and the '
      'server compares at millisecond precision: a browser\'s base '
      '${jsonEncode(browserBase)} was accepted.$vm',
      decisive: put,
    );
  }
  return Verdict.fail(
    'Versions carry $digits fraction digits (${jsonEncode(raw)}); a browser '
    'sends ${jsonEncode(browserBase)} back, and that answered '
    '${put.statusLine}.$vm',
    decisive: put,
  );
}

Future<Verdict> _versions(CheckContext ctx) async {
  final versions = [await ctx.fixtures.create('versions')];
  for (var i = 0; i < 5; i++) {
    versions.add(await ctx.fixtures.update(versions.last));
  }
  final wrong = <String>[];
  Exchange? decisive;
  for (var i = 1; i < versions.length; i++) {
    final before = versions[i - 1];
    final after = versions[i];
    if (!after.at.isAfter(before.at)) {
      decisive ??= after.exchange;
      wrong.add(
        'write ${i + 1} got ${jsonEncode(after.raw)} after write $i\'s '
        '${jsonEncode(before.raw)}',
      );
    }
  }
  final list = versions.map((v) => jsonEncode(v.raw)).join(', ');
  // Milliseconds at least: digits a server writes may drop trailing zeros
  // (Go's RFC3339Nano writes `.12Z` for `.120`), so one version of six
  // showing three is enough. Integer timestamps are milliseconds since the
  // epoch; any non-zero sub-second millisecond proves millisecond precision.
  final digits = [
    for (final version in versions)
      switch (version.raw) {
        final String raw => _fractionDigits(raw),
        final int raw => raw % 1000 == 0 ? 0 : 3,
        _ => 0,
      },
  ];
  final finest = digits.reduce((a, b) => a > b ? a : b);
  if (wrong.isEmpty && finest < 3) {
    return Verdict.fail(
      'Six writes of one record back to back: $list — no version keeps '
      'milliseconds. A server that keeps whole seconds (or less than '
      'milliseconds) gives two writes of a record within one of them one '
      'version: an edit based on the first is accepted over the second, and '
      'a device whose cursor is on it never pulls the second. Keep '
      'milliseconds at least.',
      decisive: versions.last.exchange,
    );
  }
  final fine = finest > 6
      ? ' They carry $finest fraction digits; the Dart client keeps 6, and '
            'sends a base and a cursor cut to them: upsert.fresh-base and '
            'paging.position show whether the server compares them at that '
            'precision.'
      : '';
  if (wrong.isEmpty) {
    return Verdict.pass(
      'Six writes of one record back to back, each based on the version the '
      'one before answered: six later versions ($list), to the '
      '${finest == 3 ? 'millisecond' : '$finest-digit fraction'}.$fine',
      decisive: versions.last.exchange,
    );
  }
  return Verdict.fail(
    'Six writes of one record back to back: ${wrong.join('; ')}. Two '
    'versions with one updated_at are one version to the conflict check: a '
    'device holding the first can overwrite the second without a conflict. '
    'Stamp a write of a record later than the version it replaces.',
    decisive: decisive,
  );
}

Future<Verdict> _commitOrder(CheckContext ctx) async {
  const writes = 20;
  const limit = 5;
  final marker = await ctx.fixtures.create('commit-marker');
  var at = marker.at;
  var after = marker.id;
  String? token;
  final seen = <String>{};
  var stop = false;
  var pagesDuringBurst = 0;
  var bursting = true;
  Page? failed;
  final stored = <String, Version>{};
  final settled = Completer<void>();

  void checkSettled() {
    if (settled.isCompleted) return;
    if (failed != null || (!bursting && stored.keys.every(seen.contains))) {
      settled.complete();
    }
  }

  Future<void> poll() async {
    while (!stop && !settled.isCompleted) {
      final page = Page.read(
        await ctx.wire.pull(
          since: clientForm(at),
          afterId: after,
          pageToken: token,
          limit: limit,
        ),
      );
      if (bursting) pagesDuringBurst++;
      if (page.problem != null) {
        failed = page;
        checkSettled();
        return;
      }
      for (final id in page.ids) {
        if (id != null) seen.add(id);
      }
      if (page.items.isNotEmpty) {
        final position = positionOf(page.items.last);
        if (position != null) (at, after) = position;
      }
      token = page.next;
      checkSettled();
      if (!stop &&
          !settled.isCompleted &&
          page.items.length < limit &&
          token == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
  }

  final poller = poll();
  final List<Exchange> answers;
  try {
    final ids = [for (var i = 0; i < writes; i++) ctx.fixtures.newId('burst')];
    answers = await Future.wait([
      for (final id in ids)
        ctx.wire.put(id, {
          'id': id,
          ...ctx.fixtures.body(),
        }, key: ctx.fixtures.key()),
    ]);
    for (final (index, answer) in answers.indexed) {
      final version = Version.from(answer, id: ids[index]);
      if (version != null) stored[ids[index]] = version;
    }
    bursting = false;
    checkSettled();
    if (!settled.isCompleted) {
      await settled.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
    }
  } finally {
    stop = true;
    await poller;
  }
  if (failed != null) {
    return Verdict.fail(
      'A pull while the writes landed ${failed!.problem}.',
      decisive: failed!.exchange,
    );
  }
  if (stored.isEmpty) {
    throw SetupFailure(
      'none of the $writes writes at once was answered with its record: '
      '${answers.first.statusLine}',
      answers.first,
    );
  }
  final missing = [
    for (final id in stored.keys)
      if (!seen.contains(id)) stored[id]!,
  ];
  final evidence =
      '$writes writes at once (${stored.length} answered with their record) '
      'while a client paged $limit at a time from just before them: '
      '$pagesDuringBurst page(s) during the burst.';
  if (missing.isEmpty) {
    return Verdict.pass(
      '$evidence Every row reached it. (A run proves no more than it saw.)',
    );
  }
  final behind = [
    for (final version in missing)
      if (version.at.isBefore(at) ||
          (version.at.isAtSameMomentAs(at) && version.id.compareTo(after) < 0))
        version,
  ];
  final earlier = [
    for (final version in behind)
      if (version.at.isBefore(at)) version,
  ];
  final String why;
  if (earlier.isNotEmpty) {
    why =
        ', ${behind.length} of them behind the cursor it had reached '
        '(${clientForm(at)}, $after) — e.g. ${earlier.first.id} at '
        '${jsonEncode(earlier.first.raw)}: it committed after the client had '
        'paged past that time. Stamp versions in commit order, or leave the '
        'newest seconds out of every page';
  } else if (behind.isNotEmpty) {
    why =
        ', ${behind.length} of them behind the cursor it had reached '
        '(${clientForm(at)}, $after) — e.g. ${behind.first.id}, at the '
        'cursor\'s own version with a smaller id: it committed in a '
        'millisecond the client had already paged. When two writes can get '
        'one version, a lock around each write is not enough: never give a '
        'version a pull may already have served';
  } else {
    why =
        ' — ahead of the cursor, yet no page brought them: the server leaves '
        'them out of its pages';
  }
  return Verdict.fail(
    '$evidence ${missing.length} never reached it$why.',
    decisive: (behind.isEmpty ? missing.first : behind.first).exchange,
  );
}

/// An HTTP-date in the IMF-fixdate form (`Sun, 06 Nov 1994 08:49:37 GMT`),
/// as the client reads `Retry-After` and `Date`, or null.
DateTime? httpDate(String value) {
  final match = RegExp(
    r'^[A-Z][a-z]{2}, (\d{2}) ([A-Z][a-z]{2}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
  ).firstMatch(value.trim());
  if (match == null) return null;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final month = months.indexOf(match[2]!) + 1;
  if (month == 0) return null;
  int field(int group) => int.parse(match[group]!);
  return DateTime.utc(field(3), month, field(1), field(4), field(5), field(6));
}
