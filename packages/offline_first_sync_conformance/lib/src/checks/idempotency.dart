import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// `idempotency.*`: a request sent again under its `X-Idempotency-Key`.
const idempotencyChecks = <Check>[
  Check(
    id: 'idempotency.replay',
    group: 'idempotency',
    layer: Layer.http,
    title: 'An update sent again: the same answer, stored once',
    contract:
        'A request seen before gets the answer it got then. … The client does '
        'not know whether the operation was processed. The operation remains '
        'in the outbox and is resent.',
    section: 'Idempotency',
    why:
        'Every answer lost on the way back — a dropped connection, a timeout — '
        'turns the resend of the client\'s own write into a conflict with '
        'itself, or into a second write.',
    tier: Tier.dataLoss,
    run: _replay,
  ),
  Check(
    id: 'idempotency.replay-later',
    group: 'idempotency',
    layer: Layer.http,
    title: 'Sent again after a later write: the answer it got then',
    contract:
        'A request seen before gets the answer it got then. … Store the answer '
        'of every write you applied: status and body.',
    section: 'Idempotency',
    why:
        'The client takes the answer for its own write\'s version and re-bases '
        'its queued edits onto it: answered with a later write\'s version, '
        'its next edit overwrites that write without a conflict.',
    tier: Tier.dataLoss,
    run: _replayLater,
  ),
  Check(
    id: 'idempotency.delete-replay',
    group: 'idempotency',
    layer: Layer.http,
    title: 'A delete sent again: done, not a conflict',
    contract: 'For DELETE it is sufficient to store the execution flag.',
    section: 'Idempotency',
    why:
        'The resent delete meets the tombstone of its own delete: a 409 makes '
        'a conflict of it, which a resolution may undo.',
    tier: Tier.dataLoss,
    run: _deleteReplay,
  ),
];

/// The time a replay waits, so that a server that applies it again gives it
/// another version.
const _beforeReplay = Duration(milliseconds: 5);

Future<Verdict> _replay(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final first = await fixtures.create('replay');
  final body = {
    'id': first.id,
    ...fixtures.body(),
    '_baseUpdatedAt': first.base,
  };
  final key = fixtures.key();
  final applied = await ctx.wire.put(first.id, body, key: key);
  final written =
      Version.from(applied, id: first.id) ??
      (throw SetupFailure(
        'the update answered ${applied.statusLine}',
        applied,
      ));
  await Future<void>.delayed(_beforeReplay);
  final replay = await ctx.wire.put(first.id, body, key: key);
  final again = Version.from(replay, id: first.id);
  final after = await find(ctx, first.id, from: written.at);
  final kept = after == null ? null : parsedTimestamp(rawUpdatedAtOf(after));

  if (conflictStatuses.contains(replay.status)) {
    return Verdict.fail(
      'The same PUT sent again under its key "$key" answered ${replay.status}: '
      'its base ${jsonEncode(first.base)} met the version its own first send '
      'made (${jsonEncode(written.raw)}). A client whose answer was lost '
      'resolves a conflict with its own write.',
      decisive: replay,
    );
  }
  if (again == null) {
    return Verdict.fail(
      'The same PUT sent again under its key answered ${replay.statusLine}, '
      'not the answer it got (${applied.status} with the record).',
      decisive: replay,
    );
  }
  if (!sameInstant(again.at, written.at) || !sameInstant(kept, written.at)) {
    return Verdict.fail(
      'The same PUT sent again under its key was applied again: the first '
      'send made ${jsonEncode(written.raw)}, the second answered '
      '${jsonEncode(again.raw)} and the server now has '
      '${after == null ? 'no record a pull brings' : jsonEncode(rawUpdatedAtOf(after))}.',
      decisive: replay,
    );
  }
  return Verdict.pass(
    'Sent again under its key, the update answered ${replay.status} with the '
    'same version (${jsonEncode(again.raw)}), and the server holds that one.',
    decisive: replay,
  );
}

Future<Verdict> _replayLater(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final first = await fixtures.create('replay-later');
  final field = fixtures.variedField;
  final body = {
    'id': first.id,
    ...fixtures.body(),
    '_baseUpdatedAt': first.base,
  };
  final key = fixtures.key();
  final applied = await ctx.wire.put(first.id, body, key: key);
  final written =
      Version.from(applied, id: first.id) ??
      (throw SetupFailure(
        'the update answered ${applied.statusLine}',
        applied,
      ));
  await Future<void>.delayed(_beforeReplay);
  final later = await newer(ctx, written);
  await Future<void>.delayed(_beforeReplay);
  final replay = await ctx.wire.put(first.id, body, key: key);
  final again = Version.from(replay, id: first.id);
  final after = await find(ctx, first.id, from: later.at);
  final kept = after == null ? null : parsedTimestamp(rawUpdatedAtOf(after));

  final wrong = <String>[];
  if (conflictStatuses.contains(replay.status)) {
    wrong.add(
      'answered ${replay.status}: a client whose answer was lost resolves a '
      'conflict between its own applied write and the later one — with '
      'clientWins it force-pushes the old body over the later write',
    );
  } else if (again == null) {
    wrong.add('answered ${replay.statusLine}, not the record it answered then');
  } else if (sameInstant(again.at, later.at)) {
    wrong.add(
      'answered the record as it is now (${jsonEncode(again.raw)}, the later '
      'write\'s), not the answer it got then (${jsonEncode(written.raw)}): the '
      'client takes the later write\'s version for its own, and its next edit '
      'overwrites that write without a conflict',
    );
  } else if (!sameInstant(again.at, written.at)) {
    wrong.add(
      'answered version ${jsonEncode(again.raw)}: it was applied again',
    );
  }
  if (!sameInstant(kept, later.at)) {
    wrong.add(
      'the server holds '
      '${after == null ? 'no record a pull brings' : jsonEncode(rawUpdatedAtOf(after))}, '
      'not the later write\'s ${jsonEncode(later.raw)}'
      '${field == null || after == null ? '' : ' ($field ${jsonEncode(after[field])})'}',
    );
  }
  if (wrong.isEmpty) {
    return Verdict.pass(
      'Sent again after a later write, the update answered ${replay.status} '
      'with the version it made then (${jsonEncode(written.raw)}); the later '
      'write (${jsonEncode(later.raw)}) is what the server holds.',
      decisive: replay,
    );
  }
  return Verdict.fail(
    'The PUT under the key "$key", sent again after a later write of the '
    'record, ${wrong.join('; ')}.',
    decisive: replay,
  );
}

Future<Verdict> _deleteReplay(CheckContext ctx) async {
  final version = await ctx.fixtures.create('delete-replay');
  final key = ctx.fixtures.key();
  final delete = await ctx.wire.delete(
    version.id,
    base: version.base,
    key: key,
  );
  if (!delete.ok) {
    throw SetupFailure('the DELETE answered ${delete.statusLine}', delete);
  }
  await Future<void>.delayed(_beforeReplay);
  final replay = await ctx.wire.delete(
    version.id,
    base: version.base,
    key: key,
  );
  if (replay.ok || replay.status == 404) {
    return Verdict.pass(
      'Sent again under its key and with its base, the DELETE answered '
      '${replay.status}: done, for the client'
      '${replay.status == delete.status ? ' — the answer it got then' : ''}.',
      decisive: replay,
    );
  }
  return Verdict.fail(
    'The DELETE sent again under its key "$key" answered '
    '${replay.statusLine}'
    '${conflictStatuses.contains(replay.status) ? ': its base met the version '
              'its own first send made — a conflict with itself' : ''}.',
    decisive: replay,
  );
}
