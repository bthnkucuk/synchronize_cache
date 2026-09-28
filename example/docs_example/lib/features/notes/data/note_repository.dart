import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/data/edit_writer.dart';
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:uuid/uuid.dart';

/// The signed-in user's notes — the same three rules as `TodoRepository`:
/// write locally first, queue the operation in the same transaction, and
/// hand `replaceAndEnqueue` the version that was edited (`baseUpdatedAt`)
/// and the fields that actually changed.
final class NoteRepository {
  /// [userId] is the signed-in user, stamped on every note created here,
  /// and [deviceId] this device, stamped on every note it writes — see
  /// `TodoRepository`.
  new(this._db, SyncableTable<Note> syncTable, {this.userId, this.deviceId})
    : _writer = SyncWriter<AppDatabase>(_db).forTable(syncTable),
      _edits = EditWriter<Note>(_db, syncTable);

  final AppDatabase _db;

  /// Whose notes these are; `null` in tests that do not care.
  final String? userId;

  /// Which device writes them; `null` in tests that do not care.
  final String? deviceId;

  /// [deviceId] as a row's new device — the row's own when there is none.
  Value<String?> get _stamp =>
      deviceId == null ? const Value.absent() : Value(deviceId);

  final SyncEntityWriter<Note, AppDatabase> _writer;
  final EditWriter<Note> _edits;

  static const _uuid = Uuid();

  /// The notes that are not deleted, pinned first, then the newest — as
  /// they change.
  Stream<List<Note>> watchAll() => _live().watch();

  /// The notes that are not deleted, in the order of [watchAll].
  Future<List<Note>> getAll() => _live().get();

  /// [id] as it is stored, deleted or not; `null` when there is none.
  Future<Note?> getById(String id) =>
      (_db.select(_db.notes)..where((n) => n.id.equals(id))).getSingleOrNull();

  /// [id] as it changes; `null` while there is none.
  Stream<Note?> watchById(String id) => (_db.select(
    _db.notes,
  )..where((n) => n.id.equals(id))).watchSingleOrNull();

  SimpleSelectStatement<$NotesTable, Note> _live() => _db.select(_db.notes)
    ..where((n) => n.deletedAt.isNull() & n.deletedAtLocal.isNull())
    ..orderBy([
      (n) => OrderingTerm(expression: n.pinned, mode: OrderingMode.desc),
      (n) => OrderingTerm(expression: n.updatedAt, mode: OrderingMode.desc),
    ]);

  /// Writes a new note, with a fresh UUID, and queues it.
  Future<Note> create({
    required String title,
    String? body,
    bool pinned = false,
  }) async {
    final now = DateTime.now().toUtc();
    final note = Note(
      id: _uuid.v4(),
      userId: userId,
      deviceId: deviceId,
      title: title,
      body: body,
      pinned: pinned,
      updatedAt: now,
    );
    await _writer.insertAndEnqueue(note, localTimestamp: now);
    return note;
  }

  /// Changes the fields of [note] the caller gives a new value, and nothing
  /// else — laid over the row as it is now, like `TodoRepository.update`,
  /// which says why.
  ///
  /// `null` leaves [title] and [pinned] as they are; [body] takes a [Value]:
  /// `Value(null)` clears it, leaving it out keeps it. The changed fields
  /// are named in the snake_case of the JSON payload. Nothing changed,
  /// nothing is written. Throws a [StateError] when the note was deleted
  /// meanwhile.
  Future<Note> update(
    Note note, {
    String? title,
    Value<String?> body = const Value.absent(),
    bool? pinned,
  }) {
    // Case W3 (docs/cases.md): the operation names the fields this edit
    // changed — what the notes' merge keeps from this device.
    final changedFields = {
      if (title != null && title != note.title) 'title',
      if (body.present && body.value != note.body) 'body',
      if (pinned != null && pinned != note.pinned) 'pinned',
    };

    bool changed(String field) => changedFields.contains(field);
    return _edits.write(
      read: () => _editable(note),
      changedFields: changedFields,
      // Everything else comes from the row as it is — `attachment_url` too.
      // This app never attaches anything itself, and `toJson` sends every
      // field, so an address it did not know about would tell the server to
      // forget an attachment another device uploaded.
      edit: (current, now) => current.copyWith(
        title: changed('title') ? title : null,
        body: changed('body') ? body : const Value.absent(),
        pinned: changed('pinned') ? pinned : null,
        deviceId: _stamp,
        updatedAt: now,
      ),
    );
  }

  /// [note] as it is stored now; throws when it was deleted meanwhile.
  Future<Note> _editable(Note note) async {
    final current = await getById(note.id);
    if (current == null ||
        current.deletedAt != null ||
        current.deletedAtLocal != null) {
      throw StateError('"${note.title}" was deleted while it was edited');
    }
    return current;
  }

  /// Flips pinned, and nothing else.
  Future<Note> togglePinned(Note note) => update(note, pinned: !note.pinned);

  /// Deletes [note] here — a soft delete — and queues the delete against
  /// the version the user saw.
  Future<void> delete(Note note) async {
    final now = DateTime.now().toUtc();
    // `updatedAt` moves forward too — see `TodoRepository.delete`.
    final deleted = note.copyWith(
      deletedAtLocal: Value(now),
      deviceId: _stamp,
      updatedAt: now,
    );
    await _writer.writeAndEnqueueDelete(
      localWrite: () async {
        await _db.update(_db.notes).replace(deleted.toInsertable());
      },
      id: note.id,
      baseUpdatedAt: note.updatedAt,
      localTimestamp: now,
    );
  }
}
