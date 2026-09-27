import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:uuid/uuid.dart';

import '../database/database.dart';

/// Repository for managing notes with offline-first sync support.
///
/// Same three rules as `TodoRepository`: write locally first, enqueue the
/// operation, and always hand `replaceAndEnqueue` the version that was
/// edited (`baseUpdatedAt`) plus the fields that actually changed.
class NoteRepository {
  /// [userId] is the signed-in user, stamped on every note created here —
  /// see `TodoRepository`.
  NoteRepository(this._db, SyncableTable<Note> syncTable, {this.userId})
    : _writer = SyncWriter<AppDatabase>(_db).forTable(syncTable);

  final AppDatabase _db;

  /// Whose notes these are; `null` in tests that do not care.
  final String? userId;
  final _uuid = const Uuid();
  final SyncEntityWriter<Note, AppDatabase> _writer;

  /// Watches all non-deleted notes: pinned first, then newest first.
  Stream<List<Note>> watchAll() {
    return (_db.select(_db.notes)
          ..where((n) => n.deletedAt.isNull() & n.deletedAtLocal.isNull())
          ..orderBy([
            (n) => OrderingTerm(expression: n.pinned, mode: OrderingMode.desc),
            (n) =>
                OrderingTerm(expression: n.updatedAt, mode: OrderingMode.desc),
          ]))
        .watch();
  }

  /// Gets all non-deleted notes.
  Future<List<Note>> getAll() {
    return (_db.select(
      _db.notes,
    )..where((n) => n.deletedAt.isNull() & n.deletedAtLocal.isNull())).get();
  }

  /// Gets a note by ID.
  Future<Note?> getById(String id) {
    return (_db.select(
      _db.notes,
    )..where((n) => n.id.equals(id))).getSingleOrNull();
  }

  /// Creates a new note and enqueues it for sync.
  Future<Note> create({
    required String title,
    String? body,
    bool pinned = false,
  }) async {
    final now = DateTime.now().toUtc();
    final note = Note(
      id: _uuid.v4(),
      userId: userId,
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
  /// are named in snake_case because they are matched against the JSON
  /// payload, not against the Dart field names. Nothing changed, nothing is
  /// written. Throws a [StateError] when the note was deleted meanwhile.
  Future<Note> update(
    Note note, {
    String? title,
    Value<String?> body = const Value.absent(),
    bool? pinned,
  }) {
    final changedFields = {
      if (title != null && title != note.title) 'title',
      if (body.present && body.value != note.body) 'body',
      if (pinned != null && pinned != note.pinned) 'pinned',
    };

    return _db.transaction(() async {
      final current = await getById(note.id);
      if (current == null ||
          current.deletedAt != null ||
          current.deletedAtLocal != null) {
        throw StateError('"${note.title}" was deleted while it was edited');
      }
      if (changedFields.isEmpty) return current;

      final now = DateTime.now().toUtc();
      bool changed(String field) => changedFields.contains(field);
      // Everything else comes from the row as it is — `attachment_url`
      // too. This app never attaches anything itself, and `toJson` sends
      // every field, so an address it did not know about would tell the
      // server to forget an attachment another device uploaded.
      final updated = current.copyWith(
        title: changed('title') ? title : null,
        body: changed('body') ? body : const Value.absent(),
        pinned: changed('pinned') ? pinned : null,
        updatedAt: now,
      );

      await _writer.replaceAndEnqueue(
        updated,
        baseUpdatedAt: current.updatedAt,
        changedFields: changedFields,
        localTimestamp: now,
      );
      return updated;
    });
  }

  /// Flips the pinned flag, and nothing else.
  Future<Note> togglePinned(Note note) => update(note, pinned: !note.pinned);

  /// Deletes a note (soft delete locally, enqueue for sync).
  Future<void> delete(Note note) async {
    final now = DateTime.now().toUtc();
    // `updatedAt` moves too, even though the *base* version sent to the
    // server is still the one below: a server-side tombstone carries a new
    // `updated_at`, and anything derived from this table — the search index
    // above all — only notices a row whose version moved forward.
    final deleted = note.copyWith(deletedAtLocal: Value(now), updatedAt: now);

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
