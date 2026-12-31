import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

/// Validates and trims a non-empty kind name.
@internal
String requireKind(String raw, String param) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw ArgumentError.value(raw, param, 'kind must not be empty');
  }
  return trimmed;
}

/// Indexes [tables] by trimmed kind, throwing [ArgumentError] on duplicates.
@internal
Map<String, SyncableTable<dynamic>> indexSyncTables(
  List<SyncableTable<dynamic>> tables,
) {
  final map = <String, SyncableTable<dynamic>>{};
  for (final table in tables) {
    final kind = requireKind(table.kind, 'tables.kind');
    if (map.containsKey(kind)) {
      throw ArgumentError(
        'Duplicate table kind "$kind". Each SyncableTable kind must be unique.',
      );
    }
    map[kind] = table;
  }
  return map;
}

/// Validates [rawKinds] against [tables] and returns an unmodifiable set of
/// outbox-only kinds.
@internal
Set<String> validateOutboxOnlyKinds(
  Set<String> rawKinds,
  List<SyncableTable<dynamic>> tables,
) {
  if (rawKinds.isEmpty) return const {};
  final tableKinds = {for (final t in tables) t.kind.trim()};
  final out = <String>{};
  for (final raw in rawKinds) {
    final kind = requireKind(raw, 'outboxOnlyKinds');
    if (tableKinds.contains(kind)) {
      throw ArgumentError(
        'Kind "$kind" is registered in both tables and outboxOnlyKinds.',
      );
    }
    if (!out.add(kind)) {
      throw ArgumentError('Duplicate outbox-only kind "$kind".');
    }
  }
  return Set.unmodifiable(out);
}

/// Validates `pushKinds` and `pullKinds` arguments for `SyncEngine.sync` /
/// `syncRun` and returns the effective push/pull sets.
@internal
({Set<String> push, Set<String> pull}) resolveSyncKinds({
  required Set<String> ownKinds,
  required Set<String> pullableKinds,
  required bool pullEnabled,
  Set<String>? pushKinds,
  Set<String>? pullKinds,
}) {
  if (pushKinds != null) ownKindsOf(ownKinds, pushKinds, 'pushKinds');
  if (pullKinds != null) {
    if (!pullEnabled && pullKinds.isNotEmpty) {
      throw ArgumentError.value(
        pullKinds,
        'pullKinds',
        'Cannot pull when SyncConfig.pullEnabled is false',
      );
    }
    ownKindsOf(ownKinds, pullKinds, 'pullKinds');
    final nonPullable = [
      for (final k in pullKinds)
        if (!pullableKinds.contains(k)) k,
    ]..sort();
    if (nonPullable.isNotEmpty) {
      throw ArgumentError.value(
        pullKinds,
        'pullKinds',
        'names outbox-only ${nonPullable.length == 1 ? 'kind' : 'kinds'} '
            'that cannot be pulled: ${nonPullable.join(', ')}',
      );
    }
  }
  return (push: pushKinds ?? ownKinds, pull: pullKinds ?? pullableKinds);
}

/// The kinds a push — or anything else that acts on the outbox for an
/// engine — works on: [requested] when every kind in it is in [ownKinds],
/// [ownKinds] when it is `null`, and an [ArgumentError] naming the parameter
/// [name] otherwise.
///
/// [ownKinds] is the engine's complete set of owned kinds (both table-backed
/// and outbox-only). An engine sends its own kinds only: another engine on the
/// same database queues its operations in the same outbox; taken by this one
/// they went out with the wrong transport (QA N17).
@internal
Set<String> ownKindsOf(
  Set<String> ownKinds,
  Set<String>? requested,
  String name,
) {
  if (requested == null) return ownKinds;
  final foreign = [
    for (final kind in requested)
      if (!ownKinds.contains(kind)) kind,
  ]..sort();
  if (foreign.isEmpty) return requested;
  final own = ownKinds.toList()..sort();
  throw ArgumentError.value(
    requested,
    name,
    'names ${foreign.length == 1 ? 'a kind' : 'kinds'} this engine has no '
    'table for: ${foreign.join(', ')}. It syncs '
    '${own.isEmpty ? 'nothing' : own.join(', ')}; another engine on the '
    'same database sends its own kinds',
  );
}
