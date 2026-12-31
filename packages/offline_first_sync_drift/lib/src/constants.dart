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

  /// All timestamp system fields compared as UTC moments.
  static const timestampFields = {
    updatedAt,
    updatedAtSnake,
    createdAt,
    createdAtSnake,
    ...softDeleteFields,
  };

  /// Identity and version fields excluded when checking whether an edit is
  /// already on the server (soft-delete fields stay compared).
  static const versionFields = {
    id,
    idUpper,
    uuid,
    updatedAt,
    updatedAtSnake,
    createdAt,
    createdAtSnake,
  };

  /// All sync-managed system fields excluded from business diffs and merges.
  static const systemFields = {...versionFields, ...softDeleteFields};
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
  static const conflictJson = 'conflict_json';
  static const lastId = 'last_id';
  static const key = 'key';
  static const value = 'value';
}

/// Table names.
abstract final class TableNames {
  static const syncOutbox = 'sync_outbox';
  static const syncCursors = 'sync_cursors';
  static const syncMeta = 'sync_meta';
}

/// Keys stored in `sync_meta`.
abstract final class MetaKeys {
  /// Encoded timestamp of the last completed full resync.
  static const fullResync = 'full_resync_at';

  /// Encoded timestamp present while a full resync is under way; removed on
  /// completion so an interrupted resync resumes from the cursors it reached.
  static const fullResyncInProgress = 'full_resync_in_progress';

  /// Stable user id that claimed this database (`SyncDatabaseMixin.claimSyncOwner`).
  static const owner = 'owner';
}
