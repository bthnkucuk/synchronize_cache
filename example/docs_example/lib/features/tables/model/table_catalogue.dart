import 'package:flutter/foundation.dart' show immutable;

/// A group of the Tables page: a part of the sync packages the tables in
/// it are there to show.
enum TableGroup {
  conflicts(
    'Conflicts',
    'One table per conflict strategy. Change a row here and elsewhere, '
        'send, and the row says how its strategy settled it.',
  ),
  relations(
    'Relations',
    'A parent and its children: a foreign key the pull must not break, a '
        'key of two columns, a delete that takes the children along — and '
        'what becomes of the tombstones.',
  ),
  transport(
    'Transport',
    'Many small rows, and how they travel: in batches, a few at a time, '
        "and when the server's Retry-After says.",
  ),
  writing(
    'Writing',
    'What an edit queues: only the fields it changed — and giving up on '
        'edits that were never sent.',
  );

  const new(this.title, this.subtitle);

  final String title;
  final String subtitle;
}

/// One feature a table shows: its name and what it is, in a sentence —
/// and the case of `docs/cases.md` that tells it.
@immutable
final class TableFeature {
  const new(this.name, this.sentence, {this.caseId});

  final String name;
  final String sentence;

  /// The case's id in the catalogue (`R1`); `null` for none.
  final String? caseId;
}

/// A table on the Tables page: its kind (the SQL table's name), its group,
/// the badges printed on its head, and the features it shows.
@immutable
final class ShownTable {
  const new({
    required this.kind,
    required this.group,
    required this.badges,
    required this.sentence,
    this.features = const [],
  });

  /// The kind — also the SQL table's name, and the backend's `/{kind}`.
  final String kind;
  final TableGroup group;

  /// A strategy (`serverWins`) or the features' short names.
  final List<String> badges;

  /// What the table is, in one sentence.
  final String sentence;

  /// What it shows, feature by feature.
  final List<TableFeature> features;

  /// The case ids of [features].
  Iterable<String> get caseIds => [
    for (final feature in features) ?feature.caseId,
  ];
}

/// Every table of the page, in its order — the groups in
/// [TableGroup.values]' order.
const shownTables = <ShownTable>[
  ShownTable(
    kind: 'tags',
    group: TableGroup.conflicts,
    badges: ['serverWins'],
    sentence:
        'The server keeps its version: a rename made here loses to one made '
        'elsewhere, every field of it.',
    features: [
      TableFeature(
        'serverWins',
        'On a conflict the server\'s version replaces this device\'s edit; '
            'the queued change is dropped.',
        caseId: 'C3',
      ),
    ],
  ),
  ShownTable(
    kind: 'preferences',
    group: TableGroup.conflicts,
    badges: ['clientWins'],
    sentence:
        "This device's version is forced onto the server, every field of it "
        '— one row per device.',
    features: [
      TableFeature(
        'clientWins',
        "On a conflict this device's version is sent again with "
            'X-Force-Update: a change made elsewhere to another field is '
            'overwritten.',
        caseId: 'C4',
      ),
    ],
  ),
  ShownTable(
    kind: 'progress',
    group: TableGroup.conflicts,
    badges: ['lastWriteWins'],
    sentence:
        'The later write wins, whole — and "later" is what the clocks say.',
    features: [
      TableFeature(
        'lastWriteWins',
        "The edit's time on this device's clock against the server's time "
            'of its version: the later one wins.',
        caseId: 'C5',
      ),
    ],
  ),
  ShownTable(
    kind: 'counters',
    group: TableGroup.conflicts,
    badges: ['merge'],
    sentence:
        "A merge function keeps every device's highest count: no increment "
        'is lost.',
    features: [
      TableFeature(
        'merge',
        'The table\'s mergeFunction decides; the result is written onto '
            'the server based on the version it was decided against.',
        caseId: 'C6',
      ),
    ],
  ),
  ShownTable(
    kind: 'checklists',
    group: TableGroup.relations,
    badges: ['foreign key', 'composite key', 'tombstones', 'purge'],
    sentence:
        'Checklists and their items: the items reference their checklist '
        '(ON DELETE CASCADE), and are keyed on (checklist_id, position).',
    features: [
      TableFeature(
        'Children kept',
        'A pulled update of a checklist is an upsert of its row, never a '
            'delete and an insert: with foreign keys on, that delete would '
            'have taken its items along.',
        caseId: 'R1',
      ),
      TableFeature(
        'A composite key',
        'An item\'s key is two columns; the engine finds it by its id column '
            '(SyncableTable.entityIdColumn), which holds the id the server '
            'keys it on.',
        caseId: 'R2',
      ),
      TableFeature(
        'A delete that cascades',
        'Deleting a checklist tombstones its items on the server; the next '
            'pull brings the tombstones, and a restore brings them back.',
        caseId: 'R3',
      ),
      TableFeature(
        'A first pull after many deletions',
        'A device that pulls a kind for the first time lists the live rows '
            'alone; the tombstones of rows it never had are hidden.',
        caseId: 'R4',
      ),
      TableFeature(
        'A purged tombstone',
        'A delete whose tombstone the server forgot before this device '
            'pulled never arrives: the row stays until a full resync that '
            'clears the tables.',
        caseId: 'R5',
      ),
    ],
  ),
  ShownTable(
    kind: 'readings',
    group: TableGroup.transport,
    badges: ['batch push', 'concurrency', 'Retry-After'],
    sentence:
        'Measurements, written once: sent by an engine of their own whose '
        'transport batches them.',
    features: [
      TableFeature(
        'Batch push',
        'The queued readings go out as POST /batch requests of 25 '
            'operations; each operation gets its own answer, so a refused '
            'reading is refused alone.',
        caseId: 'T1',
      ),
      TableFeature(
        'Push concurrency',
        'Two batch requests in flight at a time (pushConcurrency: 2).',
        caseId: 'T2',
      ),
      TableFeature(
        'Retry-After',
        'A 429 that says how long to wait is retried after that long, not '
            "after the transport's own backoff.",
        caseId: 'T3',
      ),
    ],
  ),
  ShownTable(
    kind: 'labels',
    group: TableGroup.writing,
    badges: ['changedFields', 'autoPreserve', 'purge'],
    sentence:
        'A name, a colour and a note that change on their own: an edit queues '
        'the fields it changed — the request still carries the whole row, and '
        'the changed fields tell a merge which of them are this device\'s.',
    features: [
      TableFeature(
        'Partial updates',
        'replaceAndEnqueueDiff works out what changed: a new colour queues '
            '"colour", not the whole row.',
        caseId: 'W3',
      ),
      TableFeature(
        'A merge by field',
        'A colour changed here and a note changed elsewhere are both kept '
            '(autoPreserve).',
        caseId: 'C2',
      ),
      TableFeature(
        'Giving up on old edits',
        'The label edits queued longer than a minute are dropped from the '
            'outbox — the rows keep them, and the server never gets them.',
        caseId: 'W9',
      ),
    ],
  ),
];

/// The table of [kind], or `null` for a kind the page does not show.
ShownTable? shownTable(String kind) {
  for (final table in shownTables) {
    if (table.kind == kind) return table;
  }
  return null;
}
