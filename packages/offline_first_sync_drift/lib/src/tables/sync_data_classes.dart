class SyncOutboxData {
  final String opId;
  final String kind;
  final String entityId;
  final String op;
  final String? payload;
  final int ts;
  final int tryCount;
  final int? baseUpdatedAt;
  final String? changedFields;
  final int? lastTriedAt;
  final String? lastError;
  final String? conflictJson;

  const SyncOutboxData({
    required this.opId,
    required this.kind,
    required this.entityId,
    required this.op,
    this.payload,
    required this.ts,
    required this.tryCount,
    this.baseUpdatedAt,
    this.changedFields,
    this.lastTriedAt,
    this.lastError,
    this.conflictJson,
  });
}

class SyncCursorData {
  final String kind;
  final int ts;
  final String lastId;

  const SyncCursorData({
    required this.kind,
    required this.ts,
    required this.lastId,
  });
}

class SyncMetaData {
  final String key;
  final String value;

  const SyncMetaData({required this.key, required this.value});
}
