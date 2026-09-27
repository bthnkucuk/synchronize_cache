import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:uuid/uuid.dart';

import '../database/database.dart';

/// Repository for managing todos with offline-first sync support.
///
/// All CRUD operations:
/// 1. Update local database immediately
/// 2. Enqueue operation for sync to server
class TodoRepository {
  /// [userId] is the signed-in user, stamped on every todo created here; the
  /// server stamps the same one from the token anyway, and the search index
  /// files the row under it.
  TodoRepository(this._db, SyncableTable<Todo> syncTable, {this.userId})
    : _writer = SyncWriter<AppDatabase>(_db).forTable(syncTable);

  final AppDatabase _db;

  /// Whose todos these are; `null` in tests that do not care.
  final String? userId;
  final _uuid = const Uuid();
  final SyncEntityWriter<Todo, AppDatabase> _writer;

  /// Watches all non-deleted todos, ordered by priority and title.
  Stream<List<Todo>> watchAll() {
    return (_db.select(_db.todos)
          ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
          ..orderBy([
            (t) => OrderingTerm(expression: t.priority),
            (t) => OrderingTerm(expression: t.title),
          ]))
        .watch();
  }

  /// Gets all non-deleted todos.
  Future<List<Todo>> getAll() {
    return (_db.select(_db.todos)
          ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
          ..orderBy([
            (t) => OrderingTerm(expression: t.priority),
            (t) => OrderingTerm(expression: t.title),
          ]))
        .get();
  }

  /// Gets a todo by ID.
  Future<Todo?> getById(String id) {
    return (_db.select(
      _db.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// Creates a new todo.
  ///
  /// Generates a UUID for the id and enqueues for sync.
  Future<Todo> create({
    required String title,
    String? description,
    bool completed = false,
    int priority = 3,
    DateTime? dueDate,
  }) async {
    final now = DateTime.now().toUtc();
    final id = _uuid.v4();

    // Validate priority range (1-5)
    final validPriority = priority.clamp(1, 5);

    final todo = Todo(
      id: id,
      userId: userId,
      title: title,
      description: description,
      completed: completed,
      priority: validPriority,
      dueDate: dueDate,
      updatedAt: now,
    );

    await _writer.insertAndEnqueue(todo, localTimestamp: now);

    return todo;
  }

  /// Changes the fields of [todo] the caller gives a new value, and nothing
  /// else.
  ///
  /// [todo] is the row the user was shown — by a form, by the list — and a
  /// field whose value differs from it is the user's edit. The edits are
  /// laid over the row as it is *now*, read again inside the write: another
  /// window of the app on this database, or a pull, may have changed it
  /// since [todo] was read. Writing [todo] back whole would quietly undo
  /// that change, and the engine would push the undo as this device's own
  /// edit. Two edits of the same field are last-write-wins: the later save
  /// is what stays.
  ///
  /// `null` leaves [title], [completed] and [priority] as they are. The
  /// nullable fields take a [Value], like a drift companion does:
  /// `Value(null)` clears [description] or [dueDate], and leaving them out
  /// keeps them — a plain `null` could not say which of the two it meant.
  ///
  /// The queued operation names exactly the fields that changed
  /// (`changedFields`, in the snake_case of the JSON payload), which is what
  /// a conflict is merged by and what the engine lays over the server's row
  /// when it re-bases the operation. Nothing changed, nothing is written.
  /// Throws a [StateError] when the todo was deleted meanwhile.
  Future<Todo> update(
    Todo todo, {
    String? title,
    Value<String?> description = const Value.absent(),
    bool? completed,
    int? priority,
    Value<DateTime?> dueDate = const Value.absent(),
  }) {
    // Validate priority range (1-5)
    final validPriority = priority?.clamp(1, 5);
    final changedFields = {
      if (title != null && title != todo.title) 'title',
      if (description.present && description.value != todo.description)
        'description',
      if (completed != null && completed != todo.completed) 'completed',
      if (validPriority != null && validPriority != todo.priority) 'priority',
      if (dueDate.present && dueDate.value != todo.dueDate) 'due_date',
    };

    return _db.transaction(() async {
      final current = await getById(todo.id);
      if (current == null ||
          current.deletedAt != null ||
          current.deletedAtLocal != null) {
        throw StateError('"${todo.title}" was deleted while it was edited');
      }
      if (changedFields.isEmpty) return current;

      final now = DateTime.now().toUtc();
      bool changed(String field) => changedFields.contains(field);
      final updated = current.copyWith(
        title: changed('title') ? title : null,
        description: changed('description')
            ? description
            : const Value.absent(),
        completed: changed('completed') ? completed : null,
        priority: changed('priority') ? validPriority : null,
        dueDate: changed('due_date') ? dueDate : const Value.absent(),
        updatedAt: now,
      );

      await _writer.replaceAndEnqueue(
        updated,
        // The row the edits were laid over, not the one [todo] was read at.
        baseUpdatedAt: current.updatedAt,
        changedFields: changedFields,
        localTimestamp: now,
      );
      return updated;
    });
  }

  /// Toggles the completed status of a todo — and only that: its
  /// description and due date are not part of the change.
  Future<Todo> toggleCompleted(Todo todo) {
    return update(todo, completed: !todo.completed);
  }

  /// Deletes a todo (soft delete locally, enqueue for sync).
  Future<void> delete(Todo todo) async {
    final now = DateTime.now().toUtc();

    // Soft delete locally
    // `updatedAt` moves too, even though the *base* version sent to the
    // server is still the one below: a server-side tombstone carries a new
    // `updated_at`, and anything derived from this table — the search index
    // above all — only notices a row whose version moved forward.
    final deleted = todo.copyWith(deletedAtLocal: Value(now), updatedAt: now);
    await _writer.writeAndEnqueueDelete(
      localWrite: () async {
        await _db.update(_db.todos).replace(deleted.toInsertable());
      },
      id: todo.id,
      baseUpdatedAt: todo.updatedAt,
      localTimestamp: now,
    );
  }

  /// Hard deletes all soft-deleted todos (cleanup after sync).
  Future<int> cleanupDeleted() async {
    return (_db.delete(
          _db.todos,
        )..where((t) => t.deletedAt.isNotNull() | t.deletedAtLocal.isNotNull()))
        .go();
  }

  /// Upserts a todo from server (no outbox enqueue).
  ///
  /// Used during sync pull to update local database.
  Future<void> upsertFromServer(Todo todo) async {
    await _db.into(_db.todos).insertOnConflictUpdate(todo.toInsertable());
  }

  /// Hard deletes a todo from server (no outbox enqueue).
  ///
  /// Used when server confirms a delete operation.
  Future<void> hardDeleteFromServer(String id) async {
    await (_db.delete(_db.todos)..where((t) => t.id.equals(id))).go();
  }

  /// Gets IDs of all soft-deleted todos.
  Future<List<String>> getDeletedIds() async {
    final rows =
        await (_db.select(_db.todos)..where(
              (t) => t.deletedAt.isNotNull() | t.deletedAtLocal.isNotNull(),
            ))
            .get();
    return rows.map((t) => t.id).toList();
  }

  /// Creates a todo with explicit ID (for testing).
  Future<Todo> createWithId(Todo todo) async {
    final now = DateTime.now().toUtc();
    final todoWithTime = todo.copyWith(updatedAt: now);

    await _writer.insertAndEnqueue(todoWithTime, localTimestamp: now);

    return todoWithTime;
  }
}
