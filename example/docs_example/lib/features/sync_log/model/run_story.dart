import 'package:docs_example/design/design.dart' show counted, groupDigits;
import 'package:docs_example/features/sync/cubit/sync_service.dart'
    show SyncService;
import 'package:docs_example/features/sync_log/model/row_compare.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How a story reads: the tone its verdict is printed in.
enum StoryMood { good, info, caution, conflict, bad, quiet }

/// Who a field's value in the end is.
enum FieldWinner {
  /// This device's value.
  yours,

  /// The server's — the other device's.
  theirs,

  /// Neither: the merge function computed it.
  merged,

  /// Both sides had it the same.
  same,

  /// A pull: the value arrived (a new row, or a field that changed).
  arrived,
}

/// One field of a record in a story: what each side had, what it is now,
/// who won, and why.
@immutable
final class FieldStory {
  const new({
    required this.name,
    required this.winner,
    required this.why,
    this.here,
    this.server,
    this.result,
  });

  /// The field, in words (`due date`).
  final String name;

  /// This device's value (a pull: the value before), in words; `null` when
  /// this side has none.
  final String? here;

  /// The server's value, in words.
  final String? server;

  /// The value now.
  final String? result;
  final FieldWinner winner;

  /// Why, in a few words.
  final String why;

  @override
  bool operator ==(Object other) =>
      other is FieldStory &&
      other.name == name &&
      other.here == here &&
      other.server == server &&
      other.result == result &&
      other.winner == winner &&
      other.why == why;

  @override
  int get hashCode => Object.hash(name, here, server, result, winner, why);

  @override
  String toString() => 'FieldStory($name: ${winner.name} — $why)';
}

/// One record of a run, told: a headline, a verdict, the story in
/// sentences, and its fields.
@immutable
final class OperationStory {
  const new({
    required this.headline,
    required this.verdict,
    required this.mood,
    required this.sentences,
    this.fields = const [],
    this.from,
  });

  /// `Sent and accepted`, `Conflict — serverWins kept the server's version`.
  final String headline;

  /// The stamp: SENT, RECEIVED, CONFLICT, STUCK…
  final String verdict;
  final StoryMood mood;
  final List<String> sentences;
  final List<FieldStory> fields;

  /// Where the other side's data came from, in words (`device B`).
  final String? from;

  @override
  bool operator ==(Object other) =>
      other is OperationStory &&
      other.headline == headline &&
      other.verdict == verdict &&
      other.mood == mood &&
      listEquals(other.sentences, sentences) &&
      listEquals(other.fields, fields) &&
      other.from == from;

  @override
  int get hashCode => Object.hash(
    headline,
    verdict,
    mood,
    Object.hashAll(sentences),
    Object.hashAll(fields),
    from,
  );
}

/// The device id the Sync lab's pretend other device sends.
const labDevice = 'LAB';

/// The device id the backend stamps on changes of its own (jobs, and hooks
/// that were not told a device).
const serverDevice = 'SERVER';

/// [device] in words, from the side of [self]: `this device`, `device B`.
String deviceName(String? device, {required String self}) {
  if (device == null || device.isEmpty) return 'a device that did not say';
  if (device == self) return 'this device';
  return switch (device) {
    labDevice => "the Lab's other device",
    serverDevice => 'the server itself',
    _ => 'device $device',
  };
}

/// What a run is called — what started it: the name the sync gave the
/// call it was made for ("Pull at start", "Get changes", "Live updates
/// connected"), as the sync panel says it; for a run the engine started by
/// itself, or one kept from before the names were kept, its trigger.
String runTitle(SyncRun run) {
  final title =
      run.what ??
      switch (run.trigger) {
        SyncTrigger.manual when run.fullResync == FullResyncReason.manual =>
          SyncService.fullResyncRun,
        SyncTrigger.manual when run.push && run.pull => SyncService.syncRun,
        SyncTrigger.manual when run.push => SyncService.sendNowRun,
        SyncTrigger.manual => SyncService.getChangesRun,
        SyncTrigger.auto => SyncService.autoSyncRun,
        SyncTrigger.enqueue => 'Sent after a change',
        SyncTrigger.wake => SyncService.liveUpdateRun,
        SyncTrigger.retry => 'Retry after a failure',
      };
  return run.fullResync == FullResyncReason.scheduled
      ? '$title · full resync'
      : title;
}

/// The kinds of [run] in the order the app lists them.
List<String> runKinds(SyncRun run) => [
  for (final kind in _kindOrder)
    if (run.kinds.contains(kind)) kind,
  ...(run.kinds.where((kind) => !_kindOrder.contains(kind)).toList()..sort()),
];

const _kindOrder = [
  'todos',
  'notes',
  'tags',
  'preferences',
  'progress',
  'counters',
];

/// What started [run] and what it did, in one sentence.
String runCause(SyncRun run) {
  final kinds = _list(runKinds(run));
  final what = switch ((run.push, run.pull)) {
    (true, true) => 'sent what was queued and pulled what changed',
    (true, false) => 'sent what was queued',
    (false, true) => 'pulled what changed',
    (false, false) => 'did nothing',
  };
  final cause = switch (run.what) {
    SyncService.startRun =>
      'The app started, and live updates are off: it pulled once, so what '
          'changed elsewhere meanwhile is here',
    SyncService.catchUpRun =>
      'Live updates connected: what may have changed while they were not '
          'listening is pulled — perhaps nothing',
    SyncService.unansweredRun =>
      'Conflicts left without an answer before were asked again',
    SyncService.liveUpdateRun =>
      'The server said something changed elsewhere (a live update)',
    SyncService.socketIoUpdateRun =>
      'The server said, over socket.io, that something changed elsewhere (a '
          'live update)',
    SyncService.socketIoCatchUpRun =>
      'Live updates over socket.io connected: what may have changed while '
          'they were not listening is pulled — perhaps nothing',
    SyncService.autoSyncRun => 'The automatic sync started it',
    SyncService.backOnScreenRun =>
      'The app came back on screen, and caught up on what it missed while '
          'it was away',
    SyncService.networkBackRun =>
      'The network came back after it was lost, and the app caught up on '
          'what it missed meanwhile',
    SyncService.syncRun ||
    SyncService.sendNowRun ||
    SyncService.getChangesRun ||
    SyncService.fullResyncRun => 'You asked for it',
    _ => switch (run.trigger) {
      SyncTrigger.manual => 'You asked for it',
      SyncTrigger.auto => 'The automatic sync started it',
      SyncTrigger.enqueue =>
        'A change was made here, and "Send right after every change" sent '
            'what was queued',
      SyncTrigger.wake =>
        'The server said something changed elsewhere (a live update)',
      SyncTrigger.retry =>
        'The engine tried again by itself after a send that failed for want '
            'of a connection',
    },
  };
  final full = switch (run.fullResync) {
    FullResyncReason.manual =>
      ' — a full resync: every row read again, from the start of each kind',
    FullResyncReason.scheduled =>
      ' — as a full resync, which was due: every row read again',
    null => '',
  };
  return '$cause: it $what, of $kinds$full.';
}

/// `2 sent · 3 received · 1 conflict · no errors` — with `· 5 read again`
/// after the received when some rows of another device were read again as
/// they were here (QA round 5, CT-2), and `· 2 own changes back` when some
/// were this device's own changes coming back (QA round 4, N29): neither
/// is news.
String runCounts(SyncRun run) {
  final counts = run.counts;
  final received = counts.news;
  return [
    '${counts.sent} sent',
    switch ((counts.deletions, counts.alreadyGone)) {
      (0, 0) => '$received received',
      (final deletions, 0) =>
        '$received received (${counted(deletions, 'deletion')})',
      (0, final gone) =>
        '$received received ($gone deleted before they reached '
            'this device, or deleted here already)',
      (final deletions, final gone) =>
        '$received received (${counted(deletions, 'deletion')}; '
            '$gone deleted before they reached this device, or deleted here '
            'already)',
    },
    if (counts.readAgain > 0) '${counts.readAgain} read again',
    if (counts.echoes > 0) '${counted(counts.echoes, 'own change')} back',
    counted(counts.conflicts, 'conflict'),
    if (counts.skipped > 0) '${counts.skipped} skipped',
    counts.errors == 0 ? 'no errors' : counted(counts.errors, 'error'),
  ].join(' · ');
}

/// The pages a run pulled: `tags: 50 × 24 · 3` (three or more pages of one
/// size in a row are counted); `null` for one page of each kind or none —
/// unless the run failed, when what it stored before the failure is the
/// story (`tags: 50`).
String? runPages(SyncRun run) {
  final byKind = <String, List<int>>{};
  for (final page in run.pages) {
    if (run.failed && page.rows == 0) continue;
    (byKind[page.kind] ??= []).add(page.rows);
  }
  if (byKind.isEmpty) return null;
  if (!run.failed && byKind.values.every((pages) => pages.length < 2)) {
    return null;
  }
  return [
    for (final MapEntry(key: kind, value: pages) in byKind.entries)
      '$kind: ${_pageSizes(pages)}',
  ].join('; ');
}

/// `50 × 24 · 3`, `50 · 50 · 23`.
String _pageSizes(List<int> pages) {
  final parts = <String>[];
  for (var start = 0; start < pages.length;) {
    var end = start;
    while (end + 1 < pages.length && pages[end + 1] == pages[start]) {
      end++;
    }
    final size = groupDigits(pages[start]);
    final count = end - start + 1;
    parts.add(
      count >= 3 ? '$size × $count' : List.filled(count, size).join(' · '),
    );
    start = end + 1;
  }
  return parts.join(' · ');
}

/// How long [run] took, in words: `240 ms`, `6.1 s`.
String? runTook(SyncRun run) {
  final took = run.took;
  if (took == null) return null;
  final ms = took.inMilliseconds;
  return ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s';
}

/// A time as the log prints it: `14:03:27`, this device's time.
String clockTime(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

/// How [kind] settles a conflict, in words.
String strategyOfKind(String kind) => switch (kind) {
  'todos' => 'the conflict dialog (manual)',
  'notes' => 'the notes\' automatic merge (autoPreserve)',
  'tags' => 'serverWins',
  'preferences' => 'clientWins',
  'progress' => 'lastWriteWins',
  'counters' => 'merge',
  'labels' ||
  'checklists' ||
  'checklist_items' => 'the field-by-field merge (autoPreserve)',
  'readings' => 'clientWins',
  _ => 'its strategy',
};

/// What one record of [kind] is called.
String nounOfKind(String kind) => switch (kind) {
  'todos' => 'todo',
  'notes' => 'note',
  'tags' => 'tag',
  'preferences' => 'preferences',
  'progress' => 'reading position',
  'counters' => 'tally',
  'labels' => 'label',
  'checklists' => 'checklist',
  'checklist_items' => 'checklist item',
  'readings' => 'reading',
  _ => 'record',
};

/// [field] in words.
String fieldName(String field) => switch (field) {
  'completed' => 'done',
  'due_date' => 'due date',
  'attachment_url' => 'attachment',
  _ => field.replaceAll('_', ' '),
};

/// [value] in words.
String showValue(Object? value) {
  if (value == null) return '(empty)';
  if (value is bool) return value ? 'yes' : 'no';
  if (value is Map) {
    if (value.isEmpty) return '(none)';
    return value.entries.map((e) => '${e.key} ${e.value}').join(' · ');
  }
  if (value is List) return value.isEmpty ? '(none)' : value.join(', ');
  if (value is String) {
    if (value.isEmpty) return '(empty)';
    if (_isoDate.hasMatch(value)) return value.substring(0, 10);
    return '“$value”';
  }
  return '$value';
}

final _isoDate = RegExp(r'^\d{4}-\d{2}-\d{2}T');

/// Whether [row], a row as this device had it, was deleted here already —
/// a tombstone of the server's, or one of this device's own that waits to
/// be sent.
bool _deletedIn(Map<String, Object?> row) =>
    row['deleted_at'] != null ||
    row['deletedAt'] != null ||
    row['deleted_at_local'] != null ||
    row['deletedAtLocal'] != null;

/// The story of [op], a record of [run].
OperationStory storyOf(SyncRunOperation op, SyncRun run) =>
    switch (op.direction) {
      SyncOpDirection.pull => _pullStory(op, run),
      SyncOpDirection.push => _pushStory(op, run),
    };

// ---------------------------------------------------------------------------
// Pulls
// ---------------------------------------------------------------------------

/// What happened to a pulled row of [kind] that this device still had a
/// change of queued, from [who]: the pull does not store a version over
/// such a row (`CacheUpdateEvent.waiting`) — it keeps this device's until
/// the change is sent, and the change meets the pulled version as the
/// conflict it is (case P6, `docs/cases.md`). It used to be written over
/// the row.
String _keptForQueued(String who, String kind) =>
    'This device still had a change of it queued, so the pull did not '
    "store $who's version over it: the row keeps this device's until the "
    "change is sent, and the change meets $who's version as a conflict at "
    'the next push — settled by ${strategyOfKind(kind)}.';

OperationStory _pullStory(SyncRunOperation op, SyncRun run) {
  final self = run.device;
  final from = op.fromDevice;
  final who = deviceName(from, self: self);
  final noun = nounOfKind(op.kind);
  final queued = op.queuedHere ? _keptForQueued(who, op.kind) : null;

  if (op.outcome == SyncOpOutcome.skipped) {
    // A row the database refused is a `DatabaseException` ("… could not be
    // stored") since core 0.3, one `fromJson` cannot read a
    // `ParseException` ("… could not be read"): both were "cannot read".
    final refused = op.error?.contains('could not be stored') ?? false;
    final what = refused
        ? "The server sent a $noun this device's database refused"
        : 'The server sent a $noun this app cannot read';
    return OperationStory(
      headline: refused
          ? 'Skipped: this device could not store it'
          : 'Skipped: this app cannot read it',
      verdict: 'Skipped',
      mood: StoryMood.bad,
      sentences: [
        '$what${op.error == null ? '' : ' — ${op.error}'}.',
        'It was skipped (skipInvalidPulledRows) and the rest of the page '
            'was stored: the cursor moved past it, so one bad row never '
            'stops the kind from syncing. It counts as an error of the run.',
      ],
    );
  }

  final pulled = op.pulled ?? const {};
  final before = op.before;
  // A tombstone of a row this device had deleted already, or never had —
  // a full resync reads every row again, deletes included: no news, and
  // not told as a delete that just arrived (QA 2026-09-28 F9).
  if (op.tombstone && (before == null || _deletedIn(before))) {
    return OperationStory(
      headline: before == null
          ? 'Deleted before it reached this device'
          : 'Already deleted here',
      verdict: 'Same',
      mood: StoryMood.quiet,
      from: who,
      sentences: [
        before == null
            ? '${_capital(who)} deleted this $noun before this device ever '
                  'had it. The pull brought its tombstone anyway; there was '
                  'nothing here to remove.'
            : 'This device had deleted this $noun already; the pull brought '
                  'its tombstone again — a full resync reads every row, '
                  'deletes too. Nothing changes here.',
        ?queued,
      ],
      fields: [
        FieldStory(
          name: 'deleted',
          here: before == null ? null : 'yes',
          server: 'yes',
          result: 'yes',
          winner: before == null ? FieldWinner.arrived : FieldWinner.same,
          why: before == null ? 'never here' : 'deleted on both sides',
        ),
      ],
    );
  }
  if (op.tombstone && op.queuedHere) {
    return OperationStory(
      headline: 'Deleted by $who — not stored over a change here',
      verdict: 'Waiting',
      mood: StoryMood.caution,
      from: who,
      sentences: [
        '${_capital(who)} deleted this $noun.',
        _keptForQueued(who, op.kind),
      ],
      fields: const [
        FieldStory(
          name: 'deleted',
          here: 'no',
          server: 'yes',
          result: 'no',
          winner: FieldWinner.yours,
          why: 'a change of it waits here',
        ),
      ],
    );
  }
  if (op.tombstone) {
    return OperationStory(
      headline: 'Deleted by $who',
      verdict: 'Deleted',
      mood: StoryMood.quiet,
      from: who,
      sentences: [
        '${_capital(who)} deleted this $noun. The pull brought its '
            'tombstone — a pull that simply left it out would say nothing — '
            'so it disappears from this device too.',
      ],
      fields: [
        FieldStory(
          name: 'deleted',
          here: 'no',
          server: 'yes',
          result: 'yes',
          winner: FieldWinner.theirs,
          why: '$who deleted it',
        ),
      ],
    );
  }

  if (before == null) {
    return OperationStory(
      headline: from == self ? 'Back from the server' : 'New from $who',
      verdict: 'New',
      mood: StoryMood.info,
      from: who,
      sentences: [
        from == self
            ? 'This device wrote it, and the server sent it back — a full '
                  'resync reads every row again, this device\'s own ones too.'
            : '${_capital(who)} created this $noun; this device had never '
                  'had it.',
        ?queued,
      ],
      fields: [
        for (final field in contentFields([pulled]))
          if (_hasValue(pulled[field]))
            FieldStory(
              name: fieldName(field),
              server: showValue(pulled[field]),
              result: showValue(pulled[field]),
              winner: FieldWinner.arrived,
              why: 'new here',
            ),
      ],
    );
  }

  // The fields the server's row carries: one it leaves out is none it
  // changed. The app's model fills a missing field in (a tag's colour), so
  // the row this device stored has it and the server's has not — a re-read
  // of a row the Lab seeded without one read "color: yellow → (empty)"
  // every time (QA round 4, N33).
  final changed = [
    for (final field in contentFields([pulled]))
      if (!sameValue(before[field], pulled[field])) field,
  ];
  if (changed.isEmpty) {
    return OperationStory(
      headline: 'Already as the server has it',
      verdict: 'Same',
      mood: StoryMood.quiet,
      from: who,
      sentences: [
        if (from == self)
          'This is this device\'s own change coming back from the server: '
              'nothing it shows changed.'
        // The version too: a full resync reads the rows nobody touched
        // again (QA round 6, N41 — every one said a newer version arrived).
        else if (sameVersion(pulled, before))
          'Read again as it was: the server has not changed it since this '
              'device last had it.'
        else
          'A newer version arrived, and nothing this device shows changed — '
              'a change that was undone, or only the version moved.',
        ?queued,
      ],
    );
  }
  if (op.queuedHere) {
    return OperationStory(
      headline: 'Changed by $who — not stored over a change here',
      verdict: 'Waiting',
      mood: StoryMood.caution,
      from: who,
      sentences: [
        '${_capital(who)} changed ${_list(changed.map(fieldName).toList())}.',
        _keptForQueued(who, op.kind),
      ],
      fields: [
        for (final field in changed)
          FieldStory(
            name: fieldName(field),
            here: showValue(before[field]),
            server: showValue(pulled[field]),
            result: showValue(before[field]),
            winner: FieldWinner.yours,
            why: 'a change of it waits here',
          ),
      ],
    );
  }
  return OperationStory(
    headline: 'Changed by $who',
    verdict: 'Changed',
    mood: StoryMood.info,
    from: who,
    sentences: [
      '${_capital(who)} changed ${_list(changed.map(fieldName).toList())}; '
          'the pull wrote its version here.',
    ],
    fields: [
      for (final field in changed)
        FieldStory(
          name: fieldName(field),
          here: showValue(before[field]),
          server: showValue(pulled[field]),
          result: showValue(pulled[field]),
          winner: FieldWinner.arrived,
          why: 'changed by $who',
        ),
    ],
  );
}

// ---------------------------------------------------------------------------
// Pushes
// ---------------------------------------------------------------------------

OperationStory _pushStory(SyncRunOperation op, SyncRun run) {
  if (op.strategy != null ||
      op.outcome == SyncOpOutcome.conflict ||
      op.server != null) {
    return _conflictStory(op, run);
  }
  final noun = nounOfKind(op.kind);
  final sent = op.sent ?? const {};
  final changed = _changedOf(op);
  final base = op.base;
  final accepted = _time(op.accepted?['updated_at']);
  final what = op.isDelete
      ? 'the delete'
      : base == null
      ? 'the new $noun'
      : 'the edit of ${_list(changed.map(fieldName).toList())}';
  final before = _before(op);
  final fields = op.isDelete
      ? const <FieldStory>[]
      : [
          for (final field in base == null ? contentFields([sent]) : changed)
            if (base != null || _hasValue(sent[field]))
              FieldStory(
                name: fieldName(field),
                here: showValue(sent[field]),
                result: showValue(sent[field]),
                winner: FieldWinner.yours,
                why: base == null ? 'created here' : 'changed here',
              ),
        ];

  switch (op.outcome) {
    case SyncOpOutcome.failed:
      final attempt = _attempt(op);
      return OperationStory(
        headline: op.environmental ? 'Not sent: waiting' : 'Not sent',
        verdict: op.environmental ? 'Waiting' : 'Failed',
        mood: StoryMood.caution,
        fields: fields,
        sentences: [
          'This device tried to send $what.',
          if (op.environmental)
            '${op.error ?? 'It did not get through'}. That is not the '
                "change's fault, so it costs no attempt: it stays queued and "
                'goes at the next sync.'
          else
            'The server refused it: ${op.error ?? 'HTTP ${op.status}'}.'
                '${attempt == null ? '' : ' That was $attempt.'} It stays '
                'queued and is tried again at the next sync.',
          ?before,
        ],
      );
    case SyncOpOutcome.stuck:
      return OperationStory(
        headline: 'Stuck: out of attempts',
        verdict: 'Stuck',
        mood: StoryMood.bad,
        fields: fields,
        sentences: [
          'This device tried to send $what, and the server refused it again: '
              '${op.error ?? 'HTTP ${op.status}'}.',
          'That was ${_attempt(op) ?? 'its last attempt'} — its last: it is '
              'not sent any more. Retry gives it a new budget; Discard puts '
              'the row back the way the server has it. Both are on the '
              "item's sync sheet.",
        ],
      );
    case SyncOpOutcome.sending:
      return OperationStory(
        headline: 'Being sent',
        verdict: 'Sending',
        mood: StoryMood.info,
        fields: fields,
        sentences: ['This device is sending $what.'],
      );
    default:
      break;
  }

  final retried = op.requests > 1
      ? 'It took ${op.requests} requests: '
            '${op.error == null ? 'the first ones got no answer' : '${op.error} first'}'
            ', then a retry got through — with the same idempotency key, so '
            'the server could tell a repeat from a new change.'
      : null;
  return OperationStory(
    headline: op.isDelete
        ? 'Deleted on the server'
        : base == null
        ? 'Created on the server'
        : 'Sent and accepted',
    verdict: 'Sent',
    mood: StoryMood.good,
    fields: fields,
    sentences: [
      if (op.isDelete)
        'This device deleted it and sent the delete'
            '${base == null ? '' : ', based on the version of ${clockTime(base)}'}. '
            'The server keeps a tombstone, so every other device learns of it '
            'at its next pull.'
      else if (base == null)
        'This device created it and sent it; the server stored it'
            '${accepted == null ? '' : ' as its version of ${clockTime(accepted)}'}.'
      else
        'This device changed ${_list(changed.map(fieldName).toList())} and sent '
            'that edit, based on the server\'s version of ${clockTime(base)}. '
            'Nobody had changed it since, so the server took it'
            '${accepted == null ? '' : ' as its version of ${clockTime(accepted)}'}.',
      ?retried,
      ?before,
    ],
  );
}

OperationStory _conflictStory(SyncRunOperation op, SyncRun run) {
  final self = run.device;
  final who = deviceName(op.fromDevice, self: self);
  final noun = nounOfKind(op.kind);
  if (op.alreadyOnServer && op.outcome == SyncOpOutcome.resolved) {
    return _alreadyOnServerStory(op, who, noun);
  }
  final server = op.server ?? const {};
  final changed = _changedOf(op);
  final strategy = op.strategy;
  final resolution = op.resolution;
  final base = op.base;
  final serverTime = op.serverTime ?? _time(server['updated_at']);

  // What the conflict was.
  // Cases C7 and C8 (docs/cases.md): a delete meeting an edit, an edit
  // meeting a tombstone — each told in its own words.
  final intro = op.isDelete
      ? 'This device deleted this $noun'
            '${base == null ? '' : ', based on the version of ${clockTime(base)}'}; '
            'meanwhile $who had changed it. The server refused the delete with '
            'a conflict and sent its version.'
      : op.serverDeleted
      ? 'This device sent its edit of ${_list(changed.map(fieldName).toList())}; '
            'meanwhile $who had deleted this $noun. The server answered with '
            'its tombstone.'
      : 'This device sent its edit of ${_list(changed.map(fieldName).toList())}'
            '${base == null ? '' : ', based on the version of ${clockTime(base)}'}; '
            'meanwhile $who had written a newer one'
            '${serverTime == null ? '' : ' (${clockTime(serverTime)})'}. The '
            'server refused the edit with a conflict'
            '${op.status == null ? '' : ' (HTTP ${op.status})'} and sent its '
            'version.';

  final decided = _decision(op, run, who);
  final headline = switch (op.outcome) {
    SyncOpOutcome.conflict when strategy == ConflictStrategy.manual =>
      'Conflict — waiting for a decision',
    SyncOpOutcome.conflict => 'Conflict — being settled',
    SyncOpOutcome.unresolved when resolution == 'deferred' =>
      'Conflict — left for later',
    SyncOpOutcome.unresolved => 'Conflict — not settled yet',
    _ => 'Conflict — ${_resolutionWords(resolution, who, forced: op.forced)}',
  };
  final mood = switch (op.outcome) {
    SyncOpOutcome.resolved => StoryMood.conflict,
    SyncOpOutcome.unresolved => StoryMood.caution,
    _ => StoryMood.conflict,
  };
  return OperationStory(
    headline: headline,
    verdict: switch (op.outcome) {
      SyncOpOutcome.resolved => 'Settled',
      SyncOpOutcome.unresolved => 'Queued',
      _ => 'Conflict',
    },
    mood: mood,
    from: who,
    sentences: [intro, ...decided],
    fields: _conflictFields(op, run, who),
  );
}

/// A conflict that settled itself: the server had what [op] would send
/// already — the same edit made on both sides, or a delete of a row
/// deleted there too (`ConflictResolvedEvent.alreadyOnServer`). Nothing was
/// sent and nobody was asked; told as the same on both sides, not as the
/// other device's version kept (QA round 3's N22).
OperationStory _alreadyOnServerStory(
  SyncRunOperation op,
  String who,
  String noun,
) {
  final sent = op.sent ?? const {};
  final server = op.server ?? const {};
  final changed = _changedOf(op);
  return OperationStory(
    headline: 'Already on the server',
    verdict: 'Same',
    mood: StoryMood.quiet,
    from: who,
    sentences: [
      if (op.isDelete)
        'This device\'s delete met the server\'s tombstone: $who had deleted '
            'this $noun too.'
      else
        'This device\'s edit of ${_list(changed.map(fieldName).toList())} '
            'met a newer version on the server: $who had made the same '
            'change.',
      'The server already had this change; nothing was sent, and nobody '
          'was asked — the row is now the server\'s version.',
    ],
    fields: [
      for (final field in changed)
        FieldStory(
          name: fieldName(field),
          here: showValue(sent[field]),
          server: showValue(server[field]),
          result: showValue(server[field]),
          winner: FieldWinner.same,
          why: 'the same on both sides',
        ),
    ],
  );
}

/// What settled the conflict of [op], in sentences.
List<String> _decision(SyncRunOperation op, SyncRun run, String who) {
  final strategy = op.strategy;
  final resolution = op.resolution;
  final forced = op.forced
      ? ' (X-Force-${op.isDelete ? 'Delete' : 'Update'}'
            '${op.forceKey == null ? '' : ', key ${_shortKey(op.forceKey!)}'})'
      : '';
  // Every resolution but clientWins's is written based on the version it was
  // decided against: the server takes it only if nobody wrote the record
  // meanwhile, and a newer record is decided against again.
  final onto = op.forced
      ? 'forced onto the server$forced'
      : 'written onto the server, based on the version it was decided '
            'against${op.resolveKey == null ? '' : ' (key ${_shortKey(op.resolveKey!)})'}';
  if (op.outcome == SyncOpOutcome.conflict) {
    return [
      if (strategy == ConflictStrategy.manual && op.kind == 'todos')
        'The conflict dialog is asking you which version to keep.'
      else
        'Its strategy is settling it.',
    ];
  }
  if (op.outcome == SyncOpOutcome.unresolved) {
    if (resolution == 'deferred') {
      return [
        'Nobody decided: the change stays queued, and the conflict asks '
            'again at the next sync — also after a restart.',
      ];
    }
    return [
      'The resolution could not be sent'
          '${op.unresolvedReason == null ? '' : ': ${op.unresolvedReason}'}',
    ];
  }
  final otherFields = _otherSideFields(op);
  switch (strategy) {
    case ConflictStrategy.serverWins:
      return [
        'The table\'s strategy is serverWins: the server\'s version is kept, '
            'every field of it, and this device\'s '
            '${op.isDelete ? 'delete is dropped — the row stays' : 'edit is dropped'}. '
            'The row here now reads as $who wrote it.',
      ];
    case ConflictStrategy.clientWins:
      return [
        'The table\'s strategy is clientWins: this device\'s version is '
            'forced onto the server$forced, every field of it.',
        if (otherFields.isNotEmpty)
          "${_capital(who)}'s change to "
              '${_list(otherFields.map(fieldName).toList())} is overwritten — '
              'the price of this strategy.',
      ];
    case ConflictStrategy.lastWriteWins:
      final mine = op.localTime;
      final theirs = op.serverTime;
      final mineLater = mine != null && theirs != null && mine.isAfter(theirs);
      return [
        'The table\'s strategy is lastWriteWins: it compares when each '
            'version was written — this edit at '
            '${mine == null ? '?' : clockTime(mine)} by this device\'s clock, '
            'the server\'s version at '
            '${theirs == null ? '?' : clockTime(theirs)} by the server\'s. '
            '${mineLater ? 'This device\'s is later, so its version wins, whole: $onto.' : 'The server\'s is later, so its version wins, whole, and this edit is dropped.'}',
        'The clocks decide, not the order the edits really happened in: a '
            'device whose clock runs behind loses to an earlier edit, one '
            'whose clock runs ahead wins with a later one.',
      ];
    case ConflictStrategy.merge:
      return [
        'The table\'s strategy is merge: its merge function decided, field '
            'by field, and the result was $onto.',
        if (op.kind == 'counters')
          'Each device counts in a slot of its own, and the merge keeps '
              'every slot\'s higher count — so no device\'s increment is lost.',
      ];
    case ConflictStrategy.autoPreserve:
      return [
        'Merged by itself (autoPreserve): the fields this device changed are '
            'this device\'s, every other field the server\'s, and the result '
            'was $onto.',
      ];
    case ConflictStrategy.manual || null:
      if (op.kind == 'notes' || op.kind != 'todos' && resolution == 'merged') {
        return [
          switch (resolution) {
            'server' when op.isDelete =>
              'The notes settle this by themselves: an edit beats a delete, '
                  'so the note comes back with $who\'s text.',
            'server' =>
              'The notes settled it by themselves by keeping the server\'s '
                  'version.',
            'client' =>
              'The notes settled it by themselves by keeping this device\'s '
                  'version, $onto.',
            _ =>
              'The notes merge by themselves (autoPreserve): the fields this '
                  'device changed are this device\'s, every other field the '
                  'server\'s; the result was $onto.',
          },
        ];
      }
      return [
        switch (resolution) {
          'server' when op.isDelete =>
            "You kept the other device's version in the dialog: the delete "
                'is dropped and the row stays.',
          'server' =>
            "You chose $who's version in the dialog: this device's edit is "
                'dropped.',
          'client' when op.isDelete =>
            'You deleted it anyway: the delete was $onto.',
          'client' => "You kept this device's version: it was $onto.",
          'merged' =>
            'You merged it field by field in the dialog; the result was '
                '$onto.',
          'discarded' => 'The change was thrown away.',
          _ => 'It was settled.',
        },
      ];
  }
}

String _resolutionWords(
  String? resolution,
  String who, {
  required bool forced,
}) => switch (resolution) {
  'server' => "$who's version kept",
  'client' when forced => "this device's version forced",
  'client' => "this device's version kept",
  'merged' => 'merged',
  'discarded' => 'change thrown away',
  _ => 'settled',
};

/// The fields of a conflict, each with who won and why.
List<FieldStory> _conflictFields(SyncRunOperation op, SyncRun run, String who) {
  final sent = op.sent ?? const {};
  final server = op.server ?? const {};
  final changed = _changedOf(op).toSet();
  final settled = op.outcome == SyncOpOutcome.resolved;
  final result = !settled
      ? null
      : switch (op.resolution) {
          'server' => server,
          'client' => sent,
          _ => op.result,
        };
  final stories = <FieldStory>[];
  final strategy = _strategyWords(op);

  if (op.isDelete || op.serverDeleted) {
    final deletedNow = switch (op.resolution) {
      'server' => op.serverDeleted,
      'client' => op.isDelete,
      'merged' when op.serverDeleted => (result?['deleted_at']) != null,
      _ => null,
    };
    stories.add(
      FieldStory(
        name: 'deleted',
        here: op.isDelete ? 'yes' : 'no',
        server: op.serverDeleted ? 'yes' : 'no',
        result: deletedNow == null ? null : (deletedNow ? 'yes' : 'no'),
        winner: deletedNow == null
            ? FieldWinner.same
            : (deletedNow == op.isDelete
                  ? FieldWinner.yours
                  : FieldWinner.theirs),
        why: op.isDelete
            ? (deletedNow == false
                  ? 'deleted here, changed by $who — the edit wins'
                  : 'deleted here')
            : (deletedNow == false
                  ? 'deleted by $who — this device\'s version brings it back'
                  : 'deleted by $who'),
      ),
    );
  }
  if (op.isDelete) return stories;

  for (final field in contentFields([sent, server, ?result])) {
    final mine = sent[field];
    final theirs = server[field];
    final now = result?[field];
    final same = sameValue(mine, theirs);
    final changedHere = changed.contains(field);
    final name = fieldName(field);
    if (same && (result == null || sameValue(now, mine))) {
      if (!changedHere) continue;
      stories.add(
        FieldStory(
          name: name,
          here: showValue(mine),
          server: showValue(theirs),
          result: result == null ? null : showValue(now),
          winner: FieldWinner.same,
          why: 'changed here to what the server has too',
        ),
      );
      continue;
    }
    final FieldWinner winner;
    final String why;
    if (result == null) {
      winner = FieldWinner.same;
      why = changedHere ? 'changed here' : 'changed by $who';
    } else if (sameValue(now, mine) && !sameValue(now, theirs)) {
      winner = FieldWinner.yours;
      why = changedHere
          ? 'you changed it here — $strategy keeps it'
          : 'not changed here, but $strategy takes this device\'s whole '
                'version: $who\'s value is overwritten';
    } else if (sameValue(now, theirs) && !sameValue(now, mine)) {
      winner = FieldWinner.theirs;
      why = changedHere
          ? 'you changed it here, but $strategy keeps the server\'s'
          : 'changed by $who, not here — the server\'s value';
    } else {
      winner = FieldWinner.merged;
      why = 'computed by the merge function from both';
    }
    stories.add(
      FieldStory(
        name: name,
        here: showValue(mine),
        server: showValue(theirs),
        result: result == null ? null : showValue(now),
        winner: winner,
        why: why,
      ),
    );
  }
  return stories;
}

String _strategyWords(SyncRunOperation op) => switch (op.strategy) {
  ConflictStrategy.manual when op.kind == 'todos' => 'your choice',
  ConflictStrategy.manual when op.kind == 'notes' => 'the notes\' merge',
  final ConflictStrategy strategy => strategy.name,
  null => 'the resolution',
};

/// The fields the other side changed and this device did not, which a
/// forced version of this device overwrites.
List<String> _otherSideFields(SyncRunOperation op) {
  final sent = op.sent ?? const {};
  final server = op.server ?? const {};
  final changed = _changedOf(op).toSet();
  return [
    for (final field in contentFields([sent, server]))
      if (!changed.contains(field) && !sameValue(sent[field], server[field]))
        field,
  ];
}

/// The fields [op] changed, in words' order; every field it sent when it
/// did not say.
List<String> _changedOf(SyncRunOperation op) {
  final fields = op.changedFields;
  if (fields == null) return contentFields([op.sent ?? const {}]);
  return [
    for (final field in fields)
      if (!syncMetaFields.contains(field)) field,
  ];
}

/// The earlier failure of [op], when it had one.
String? _before(SyncRunOperation op) {
  final last = op.lastError;
  final attempt = op.attempt;
  if (last == null || last.isEmpty) return null;
  if (last.startsWith('Unresolved conflict')) {
    return 'It had run into a conflict before, which waited for a decision; '
        'this time it was asked again against what the server has now.';
  }
  if (attempt != null && attempt > 1) {
    return 'It had failed ${counted(attempt - 1, 'time')} before '
        '(${_shortError(last)}).';
  }
  return 'The last attempt had failed (${_shortError(last)}).';
}

String? _attempt(SyncRunOperation op) {
  final attempt = op.attempt;
  final max = op.maxAttempts;
  if (attempt == null) return null;
  return max == null ? 'attempt $attempt' : 'attempt $attempt of $max';
}

String _shortError(String error) {
  final line = error.split('\n').first;
  return line.length <= 80 ? line : '${line.substring(0, 80)}…';
}

String _shortKey(String key) {
  var at = key.indexOf(':force:');
  if (at < 0) at = key.indexOf(':resolve:');
  if (at < 0 || at < 8) return key;
  return '${key.substring(0, 8)}…${key.substring(at)}';
}

/// Whether [value] says something: not null, not an empty text.
bool _hasValue(Object? value) =>
    value != null && !(value is String && value.isEmpty);

DateTime? _time(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

/// `title`, `title and done`, `title, done and priority`.
String _list(List<String> words) {
  if (words.isEmpty) return 'nothing';
  if (words.length == 1) return words.single;
  return '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';
}

String _capital(String text) =>
    text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';
