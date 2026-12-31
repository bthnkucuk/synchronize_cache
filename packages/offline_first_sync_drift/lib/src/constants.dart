// Synchronization constants.

/// Operation types in outbox.
abstract final class OpType {
  static const upsert = 'upsert';
  static const delete = 'delete';
}

/// Field names for serialization/deserialization.
abstract final class SyncFields {
  // ID fields
  static const id = 'id';
  static const idUpper = 'ID';
  static const uuid = 'uuid';

  // Timestamp fields (camelCase)
  static const updatedAt = 'updatedAt';
  static const createdAt = 'createdAt';
  static const deletedAt = 'deletedAt';
  static const deletedAtLocal = 'deletedAtLocal';

  // Timestamp fields (snake_case)
  static const updatedAtSnake = 'updated_at';
  static const createdAtSnake = 'created_at';
  static const deletedAtSnake = 'deleted_at';
  static const deletedAtLocalSnake = 'deleted_at_local';

  /// All ID fields used for lookup.
  static const idFields = [id, idUpper, uuid];

  /// All updatedAt fields used for lookup.
  static const updatedAtFields = [updatedAt, updatedAtSnake];

  /// All deletedAt fields used for lookup.
  static const deletedAtFields = [deletedAt, deletedAtSnake];

  /// All local and server soft-delete timestamp fields.
  static const softDeleteFields = {
    deletedAt,
    deletedAtSnake,
    deletedAtLocal,
    deletedAtLocalSnake,
  };
}

/// Table column names (snake_case for SQL).
abstract final class TableColumns {
  static const opId = 'op_id';
  static const kind = 'kind';
  static const entityId = 'entity_id';
  static const op = 'op';
  static const payload = 'payload';
  static const ts = 'ts';
  static const tryCount = 'try_count';
  static const baseUpdatedAt = 'base_updated_at';
  static const changedFields = 'changed_fields';
  static const lastTriedAt = 'last_tried_at';
  static const lastError = 'last_error';
  static const lastId = 'last_id';
}

/// Table names.
abstract final class TableNames {
  static const syncOutbox = 'sync_outbox';
  static const syncOutboxMeta = 'sync_outbox_meta';
  static const syncCursors = 'sync_cursors';
}

/// Special cursor kinds.
abstract final class CursorKinds {
  /// Cursor key for storing timestamp of last full resync.
  static const fullResync = '__full_resync__';

  /// Cursor key present while a full resync is under way: written when its
  /// pull starts (after the cursors were reset), removed when it completes.
  /// If it is still there when the next sync begins, that resync was
  /// interrupted and is continued from the cursors it reached.
  static const fullResyncInProgress = '__full_resync_in_progress__';

  /// Cursor key holding the user the database's sync was claimed for, in
  /// its `last_id` (`SyncDatabaseMixin.claimSyncOwner`).
  static const owner = '__owner__';
}
