import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/sync/data/edit_writer.dart';
import 'package:drift/drift.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:uuid/uuid.dart';

/// The signed-in user's todos: read from their database, and every change
/// written there first and queued for the server in the same transaction —
/// through the engine's outbox ([SyncEntityWriter]), never straight to the
/// network.
///
/// A change goes out at the next sync; nothing here waits for a server.
final class TodoRepository {
  /// [userId] is the signed-in user, stamped on every todo created here; the
  /// server stamps the same one from the token anyway, and the search index
  /// files the row under it. [deviceId] is this device (`Device.id`),
  /// stamped on every row this device writes — created, edited, deleted.
  /// [syncTable] is the table the engine syncs, so the queued operations are
  /// the engine's own.
  new(this._db, SyncableTable<Todo> syncTable, {this.userId, this.deviceId})
    : _writer = SyncWriter<AppDatabase>(_db).forTable(syncTable),
      _edits = EditWriter<Todo>(_db, syncTable);

  final AppDatabase _db;

  /// Whose todos these are; `null` in tests that do not care.
  final String? userId;

  /// Which device writes them; `null` in tests that do not care. The row
  /// says it until the server's version comes back, which says it too:
  /// the server stamps what it stores with the device that sent it.
  final String? deviceId;

  /// [deviceId] as a row's new device — the row's own when there is none.
  Value<String?> get _stamp =>
      deviceId == null ? const Value.absent() : Value(deviceId);

  final SyncEntityWriter<Todo, AppDatabase> _writer;
  final EditWriter<Todo> _edits;

  static const _uuid = Uuid();

  /// The todos that are not deleted, most urgent first, then by title — as
  /// they change.
  Stream<List<Todo>> watchAll() => _live().watch();

  /// The todos that are not deleted, in the order of [watchAll].
  Future<List<Todo>> getAll() => _live().get();

  /// [id] as it is stored, deleted or not; `null` when there is none.
  Future<Todo?> getById(String id) =>
      (_db.select(_db.todos)..where((t) => t.id.equals(id))).getSingleOrNull();

  /// [id] as it changes; `null` while there is none.
  Stream<Todo?> watchById(String id) => (_db.select(
    _db.todos,
  )..where((t) => t.id.equals(id))).watchSingleOrNull();

  SimpleSelectStatement<$TodosTable, Todo> _live() => _db.select(_db.todos)
    ..where((t) => t.deletedAt.isNull() & t.deletedAtLocal.isNull())
    ..orderBy([
      (t) => OrderingTerm(expression: t.priority),
      (t) => OrderingTerm(expression: t.title),
    ]);

  /// Writes a new todo, with a fresh UUID, and queues it: a create the
  /// server has never seen (no base version). [priority] is kept within
  /// 1–5.
  Future<Todo> create({
    required String title,
    String? description,
    bool completed = false,
    int priority = 3,
    DateTime? dueDate,
  }) async {
    final now = DateTime.now().toUtc();
    final todo = Todo(
      id: _uuid.v4(),
      userId: userId,
      deviceId: deviceId,
      title: title,
      description: description,
      completed: completed,
      priority: priority.clamp(1, 5),
      dueDate: dueDate,
      updatedAt: now,
    );
    // Case W1 (docs/cases.md): the row and the operation that sends it are
    // written in one transaction — both, or neither.
    await _writer.insertAndEnqueue(todo, localTimestamp: now);
    return todo;
  }

  /// Changes the fields of [todo] the caller gives a new value, and nothing
  /// else.
  ///
  /// [todo] is the row the user was shown — by a form, by the list — and a
  /// field whose value differs from it is the user's edit. The edits are
  /// laid over the row as it is *now*, read again inside the write
  /// ([EditWriter], which says why that is not one transaction around the
  /// writer): another window of the app on this database, or a pull, may
  /// have changed it since [todo] was read. Writing [todo] back whole would
  /// quietly undo that change, and the engine would push the undo as this
  /// device's own edit. Two edits of the same field are last-write-wins: the
  /// later save is what stays.
  ///
  /// `null` leaves [title], [completed] and [priority] as they are. The
  /// nullable fields take a [Value], like a drift companion does:
  /// `Value(null)` clears [description] or [dueDate], and leaving them out
  /// keeps them — a plain `null` could not say which of the two it meant.
  ///
  /// The queued operation names exactly the fields that changed
  /// (`changedFields`, in the snake_case of the JSON payload): what a
  /// conflict is merged by, and what the engine lays over the server's row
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
    final validPriority = priority?.clamp(1, 5);
    final changedFields = {
      if (title != null && title != todo.title) 'title',
      if (description.present && description.value != todo.description)
        'description',
      if (completed != null && completed != todo.completed) 'completed',
      if (validPriority != null && validPriority != todo.priority) 'priority',
      if (dueDate.present && dueDate.value != todo.dueDate) 'due_date',
    };

    bool changed(String field) => changedFields.contains(field);
    return _edits.write(
      read: () => _editable(todo),
      changedFields: changedFields,
      // Queued against the row the edits were laid over, not the one [todo]
      // was read at.
      edit: (current, now) => current.copyWith(
        title: changed('title') ? title : null,
        description: changed('description')
            ? description
            : const Value.absent(),
        completed: changed('completed') ? completed : null,
        priority: changed('priority') ? validPriority : null,
        dueDate: changed('due_date') ? dueDate : const Value.absent(),
        deviceId: _stamp,
        updatedAt: now,
      ),
    );
  }

  /// [todo] as it is stored now; throws when it was deleted meanwhile.
  Future<Todo> _editable(Todo todo) async {
    final current = await getById(todo.id);
    if (current == null ||
        current.deletedAt != null ||
        current.deletedAtLocal != null) {
      throw StateError('"${todo.title}" was deleted while it was edited');
    }
    return current;
  }

  /// Flips completed — and only that: the description and the due date are
  /// not part of the change, so they cannot win a conflict with old values.
  Future<Todo> toggleCompleted(Todo todo) =>
      update(todo, completed: !todo.completed);

  /// Deletes [todo] here — a soft delete, the row stays until the server
  /// agrees — and queues the delete against the version the user saw.
  Future<void> delete(Todo todo) async {
    final now = DateTime.now().toUtc();
    // `updatedAt` moves too, even though the *base* version sent to the
    // server is still the one below: a server-side tombstone carries a new
    // `updated_at`, and anything derived from this table — the search index
    // above all — only notices a row whose version moved forward.
    final deleted = todo.copyWith(
      deletedAtLocal: Value(now),
      deviceId: _stamp,
      updatedAt: now,
    );
    await _writer.writeAndEnqueueDelete(
      localWrite: () async {
        await _db.update(_db.todos).replace(deleted.toInsertable());
      },
      id: todo.id,
      baseUpdatedAt: todo.updatedAt,
      localTimestamp: now,
    );
  }

  /// Removes the soft-deleted todos for good; how many.
  Future<int> cleanupDeleted() => (_db.delete(
    _db.todos,
  )..where((t) => t.deletedAt.isNotNull() | t.deletedAtLocal.isNotNull())).go();

  /// Writes [todo] as the server has it, and queues nothing — what a pull
  /// does.
  Future<void> upsertFromServer(Todo todo) =>
      _db.into(_db.todos).insertOnConflictUpdate(todo.toInsertable());

  /// Removes [id] for good, and queues nothing: the server confirmed it.
  Future<void> hardDeleteFromServer(String id) =>
      (_db.delete(_db.todos)..where((t) => t.id.equals(id))).go();

  /// The ids of the soft-deleted todos.
  Future<List<String>> getDeletedIds() async => [
    for (final todo
        in await (_db.select(_db.todos)..where(
              (t) => t.deletedAt.isNotNull() | t.deletedAtLocal.isNotNull(),
            ))
            .get())
      todo.id,
  ];
}
