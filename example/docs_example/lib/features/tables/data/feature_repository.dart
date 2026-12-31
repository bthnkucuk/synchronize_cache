import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/settings_store.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:uuid/uuid.dart';

/// The signed-in user's rows of the feature tables — labels, checklists with
/// their items, readings — written here first and queued for the server in
/// the same transaction, like the todos (`TodoRepository`). What each write
/// queues is the point of its table: a label's edit names the fields it
/// changed (the request still carries the whole row), a checklist's delete
/// takes its items along, a reading is
/// queued without waking the session's engine (an engine of its own sends
/// the readings in batches, `ReadingsSync`).
final class FeatureRepository {
  /// [userId] and [deviceId] are stamped on every row written here — see
  /// `TodoRepository`. [clock] is this device's; a test sets it back to
  /// queue edits "a while ago".
  new(this._db, {this.userId, this.deviceId, DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;

  /// Whose rows these are; `null` in tests that do not care.
  final String? userId;

  /// Which device writes them; `null` in tests that do not care.
  final String? deviceId;

  static const _uuid = Uuid();

  final DateTime Function() _clock;

  /// How long a label's edit may wait unsent before "give up on old edits"
  /// takes it.
  static const staleAfter = Duration(minutes: 1);

  late final _labels = SyncWriter<AppDatabase>(_db)
      .forTable(labelSyncTable(_db));
  late final _checklists = SyncWriter<AppDatabase>(_db)
      .forTable(checklistSyncTable(_db));
  late final _items = SyncWriter<AppDatabase>(_db)
      .forTable(checklistItemSyncTable(_db));

  DateTime _now() => _clock().toUtc();

  // --- Labels: changedFields, the field-by-field merge, purgeOlderThan

  /// Every label of this device, deleted ones included, by name.
  Stream<List<Label>> watchLabels() => (_db.select(
    _db.labels,
  )..orderBy([(l) => OrderingTerm(expression: l.name)])).watch();

  /// A new label, queued.
  Future<Label> addLabel(
    String name, {
    String colour = 'yellow',
    String note = '',
    String? id,
  }) async {
    final at = _now();
    final label = Label(
      id: id ?? _uuid.v4(),
      userId: userId,
      deviceId: deviceId,
      name: name.trim(),
      colour: colour,
      note: note,
      updatedAt: at,
    );
    await _labels.insertAndEnqueue(label, localTimestamp: at);
    return label;
  }

  /// [label] with the given fields changed — queued with only those
  /// (`replaceAndEnqueueDiff` works them out from the row before and after).
  /// The device stamp and the owner are not part of what changed: an edit
  /// of the colour sends "colour", not "colour and device". Nothing
  /// changed, nothing is queued; returns the fields that were.
  Future<Set<String>> editLabel(
    Label label, {
    String? name,
    String? colour,
    String? note,
  }) async {
    final current = await _label(label.id);
    if (current == null) return const {};
    final at = _now();
    final after = current.copyWith(
      name: name,
      colour: colour,
      note: note,
      deviceId: Value(deviceId),
      updatedAt: at,
    );
    final changed = ChangedFieldsDiff.diffOrNullMaps(
      current.toJson(),
      after.toJson(),
      ignoredFields: labelIgnoredFields,
    );
    if (changed == null || changed.isEmpty) return const {};
    await _labels.replaceAndEnqueueDiff(
      before: current,
      after: after,
      baseUpdatedAt: current.updatedAt,
      ignoredFields: labelIgnoredFields,
      localTimestamp: at,
    );
    return changed;
  }

  /// What an edit of a label never counts as changed: the sync's own
  /// fields, the owner and the device stamp.
  static const labelIgnoredFields = {
    ...ChangedFieldsDiff.defaultIgnoredFields,
    'user_id',
    'device_id',
  };

  /// The label edits queued [olderThan] ago or longer and never sent,
  /// oldest first, each with its label's name — what [purgeLabelEdits]
  /// would drop.
  Future<List<StaleEdit>> staleLabelEdits({Duration olderThan = staleAfter}) =>
      _staleLabelEdits(_now().subtract(olderThan));

  Future<List<StaleEdit>> _staleLabelEdits(DateTime cut) async {
    final entries = await _db.outbox.getEntries(
      kinds: const {FeatureKinds.labels},
    );
    final names = {
      for (final label in await _db.select(_db.labels).get())
        label.id: label.name,
    };
    return [
      for (final entry in entries)
        if (!entry.queuedAt.isAfter(cut))
          (entry: entry, name: names[entry.entityId] ?? entry.entityId),
    ]..sort((a, b) => a.entry.queuedAt.compareTo(b.entry.queuedAt));
  }

  /// Gives up on the label edits [staleLabelEdits] names: they leave the
  /// outbox, and nothing else changes — the rows keep what was typed, the
  /// server never gets it. Returns how many went.
  ///
  /// Each label given up is remembered with the version its row was left
  /// at ([watchGivenUpLabels]): its chip says "Given up here" while the row
  /// is that version — the server holds another — instead of "Synced" (QA
  /// round 3's N9). A pull that brings the server's next version, or a full
  /// resync, replaces the row, and the chip is the session's again.
  ///
  /// The package purges them by their age, of the labels alone
  /// (`purgeOutboxOlderThan(threshold, kinds:)`, package round C) — every
  /// other kind's queue waits as it was; it took an ack of the operations
  /// listed before. They are still read first, to be remembered.
  Future<int> purgeLabelEdits({Duration olderThan = staleAfter}) async {
    final cut = _now().subtract(olderThan);
    final stale = await _staleLabelEdits(cut);
    final gone = await _db.outbox.purgeOlderThan(
      cut,
      kinds: const {FeatureKinds.labels},
    );
    await _rememberGivenUp({for (final edit in stale) edit.entry.entityId});
    return gone;
  }

  /// Where the label edits given up on this device are kept: the user's own
  /// settings, by label id, the version each row was left at.
  static const givenUpKey = 'tables.labels.given_up';

  /// The labels whose edit was given up here, each with the version its row
  /// was left at ([purgeLabelEdits]) — a row that has moved on since is the
  /// server's again.
  Stream<Map<String, DateTime>> watchGivenUpLabels() =>
      (_db.select(_db.appSettings)..where((s) => s.key.equals(givenUpKey)))
          .watchSingleOrNull()
          .map((row) => _givenUpOf(row?.value));

  Future<void> _rememberGivenUp(Set<String> ids) async {
    if (ids.isEmpty) return;
    final store = SettingsStore(_db, _db.appSettings);
    final labels = {
      for (final label in await _db.select(_db.labels).get())
        label.id: label.updatedAt,
    };
    final kept = {
      // The rows that moved on since they were given up are the server's.
      for (final MapEntry(:key, :value) in _givenUpOf(
        await store.read(givenUpKey),
      ).entries)
        if (labels[key]?.isAtSameMomentAs(value) ?? false) key: value,
      for (final id in ids) id: ?labels[id],
    };
    await store.write(
      givenUpKey,
      jsonEncode({
        for (final MapEntry(:key, :value) in kept.entries)
          key: value.toUtc().toIso8601String(),
      }),
    );
  }

  static Map<String, DateTime> _givenUpOf(String? json) {
    if (json == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(json) as Map).cast<String, Object?>().entries)
          key: ?DateTime.tryParse('$value'),
      };
    } on FormatException {
      return const {};
    }
  }

  Future<Label?> _label(String id) =>
      (_db.select(_db.labels)..where((l) => l.id.equals(id))).getSingleOrNull();

  // --- Checklists: foreign-key children, a composite key, tombstones

  /// Every checklist of this device with its items, deleted ones included:
  /// the checklists by title, the items by position.
  ///
  /// Read again when either table changes: a pull that brings an item alone
  /// — a tick from another device — writes `checklist_items` only, and a
  /// stream of the checklists would not have seen it (QA round 3's N10: the
  /// item stayed drawn unticked, "THIS DEVICE", until a reload).
  Stream<List<ChecklistWithItems>> watchChecklists() {
    final lists = _db.select(_db.checklists)
      ..orderBy([(c) => OrderingTerm(expression: c.title)]);
    final either = _db
        .customSelect(
          'SELECT 1',
          readsFrom: {_db.checklists, _db.checklistItems},
        )
        .watch();
    return either.asyncMap((_) async {
      final checklists = await lists.get();
      final items =
          await (_db.select(_db.checklistItems)..orderBy([
                (i) => OrderingTerm(expression: i.checklistId),
                (i) => OrderingTerm(expression: i.position),
              ]))
              .get();
      return [
        for (final checklist in checklists)
          (
            checklist: checklist,
            items: [
              for (final item in items)
                if (item.checklistId == checklist.id) item,
            ],
          ),
      ];
    });
  }

  /// A new checklist with [items], queued: the parent first — the items
  /// reference it — then an operation per item.
  Future<Checklist> addChecklist(
    String title,
    List<String> items, {
    String? id,
  }) async {
    final at = _now();
    final checklist = Checklist(
      id: id ?? _uuid.v4(),
      userId: userId,
      deviceId: deviceId,
      title: title.trim(),
      updatedAt: at,
    );
    await _checklists.insertAndEnqueue(checklist, localTimestamp: at);
    for (final (index, text) in items.indexed) {
      await addItem(checklist, text, position: index + 1);
    }
    return checklist;
  }

  /// One more item at the end of [checklist] (or at [position]), queued.
  Future<ChecklistItem> addItem(
    Checklist checklist,
    String title, {
    int? position,
  }) async {
    final at = _now();
    final next = position ?? await _nextPosition(checklist.id);
    final item = ChecklistItem(
      checklistId: checklist.id,
      position: next,
      id: ChecklistItem.idFor(checklist.id, next),
      userId: userId,
      deviceId: deviceId,
      title: title.trim(),
      updatedAt: at,
    );
    await _items.insertAndEnqueue(item, localTimestamp: at);
    return item;
  }

  Future<int> _nextPosition(String checklistId) async {
    final positions =
        await (_db.select(_db.checklistItems)
              ..where((i) => i.checklistId.equals(checklistId)))
            .map((i) => i.position)
            .get();
    return positions.fold<int>(0, (top, p) => p > top ? p : top) + 1;
  }

  /// [checklist] renamed, queued with the one field.
  Future<void> renameChecklist(Checklist checklist, String title) async {
    final current = await _checklist(checklist.id);
    if (current == null || current.title == title) return;
    final at = _now();
    await _checklists.replaceAndEnqueue(
      current.copyWith(title: title, deviceId: Value(deviceId), updatedAt: at),
      baseUpdatedAt: current.updatedAt,
      changedFields: const {'title'},
      localTimestamp: at,
    );
  }

  /// [item] ticked or unticked, queued with the one field.
  Future<void> toggleItem(ChecklistItem item) async {
    final current = await _item(item.id);
    if (current == null) return;
    final at = _now();
    await _items.replaceAndEnqueue(
      current.copyWith(
        done: !current.done,
        deviceId: Value(deviceId),
        updatedAt: at,
      ),
      baseUpdatedAt: current.updatedAt,
      changedFields: const {'done'},
      localTimestamp: at,
    );
  }

  /// Deletes [checklist] here — soft, like a todo: the row stays, marked,
  /// until the server agrees — and queues its delete. Its items are the
  /// server's to delete: the server tombstones them with their checklist,
  /// and a pull brings the tombstones.
  Future<void> deleteChecklist(Checklist checklist) async {
    final current = await _checklist(checklist.id);
    if (current == null) return;
    final at = _now();
    await _checklists.writeAndEnqueueDelete(
      localWrite: () async {
        await _db
            .update(_db.checklists)
            .replace(
              current
                  .copyWith(
                    deletedAtLocal: Value(at),
                    deviceId: Value(deviceId),
                    updatedAt: at,
                  )
                  .toInsertable(),
            );
      },
      id: current.id,
      baseUpdatedAt: current.updatedAt,
      localTimestamp: at,
    );
  }

  /// Brings a deleted [checklist] back, with its items: each is written
  /// again as it was, not deleted, and queued against the tombstone the
  /// server holds — the server takes a write over a tombstone whose version
  /// it was based on.
  Future<void> restoreChecklist(Checklist checklist) async {
    final current = await _checklist(checklist.id);
    if (current == null) return;
    final at = _now();
    final restored = Checklist(
      id: current.id,
      userId: current.userId,
      deviceId: deviceId,
      title: current.title,
      updatedAt: at,
    );
    await _checklists.replaceAndEnqueue(
      restored,
      baseUpdatedAt: current.updatedAt,
      localTimestamp: at,
    );
    final items = await (_db.select(
      _db.checklistItems,
    )..where((i) => i.checklistId.equals(current.id))).get();
    for (final item in items.where((item) => item.isDeleted)) {
      await _items.replaceAndEnqueue(
        ChecklistItem(
          checklistId: item.checklistId,
          position: item.position,
          id: item.id,
          userId: item.userId,
          deviceId: deviceId,
          title: item.title,
          done: item.done,
          updatedAt: at,
        ),
        baseUpdatedAt: item.updatedAt,
        localTimestamp: at,
      );
    }
  }

  Future<Checklist?> _checklist(String id) => (_db.select(
    _db.checklists,
  )..where((c) => c.id.equals(id))).getSingleOrNull();

  Future<ChecklistItem?> _item(String id) => (_db.select(
    _db.checklistItems,
  )..where((i) => i.id.equals(id))).getSingleOrNull();

  // --- Readings: queued for an engine of their own

  /// Every reading here, the newest first: this device's, and the ones
  /// another device wrote that the socket.io feed brought (case L6).
  Stream<List<Reading>> watchReadings() =>
      (_db.select(_db.readings)..orderBy([
            (r) => OrderingTerm(expression: r.takenAt, mode: OrderingMode.desc),
            (r) => OrderingTerm(expression: r.id),
          ]))
          .watch();

  /// [count] readings of [sensor], taken now one second apart, written and
  /// queued in one transaction. The ones at the positions [outOfRange]
  /// (0-based) read [Reading.outOfRange]: a value the server refuses, so a
  /// batch shows its per-operation answers landing on the right rows.
  ///
  /// Queued with the database's own `enqueue`, which does not wake the
  /// session's engine after the commit (`SyncWriter` does, to push right
  /// after a change): the readings are not that engine's to send — it has
  /// one transport, and theirs sends batches (`ReadingsSync`).
  Future<List<Reading>> addReadings(
    int count, {
    String sensor = 'thermometer',
    Set<int> outOfRange = const {},
  }) async {
    final table = readingSyncTable(_db);
    final start = _now();
    final readings = [
      for (var i = 0; i < count; i++)
        Reading(
          id: _uuid.v4(),
          userId: userId,
          deviceId: deviceId,
          sensor: sensor,
          value: outOfRange.contains(i)
              ? Reading.outOfRange
              : 18 + (i * 7 % 50) / 10,
          takenAt: start.add(Duration(seconds: i)),
          updatedAt: start,
        ),
    ];
    await _db.transaction(() async {
      for (final reading in readings) {
        await _db.into(_db.readings).insert(reading.toInsertable());
        await _db.outbox.enqueue(
          UpsertOp.create(
            kind: table.kind,
            id: reading.id,
            localTimestamp: start,
            opId: _uuid.v4(),
            payloadJson: table.toJson(reading),
          ),
        );
      }
    });
    return readings;
  }
}

/// A label's edit that waited too long unsent: the operation, and the
/// label's name.
typedef StaleEdit = ({OutboxEntry entry, String name});

/// A checklist and its items, as the Tables page shows them.
typedef ChecklistWithItems = ({Checklist checklist, List<ChecklistItem> items});
