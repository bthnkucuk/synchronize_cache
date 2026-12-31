import 'package:collection/collection.dart' show ListExtensions;
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/constants.dart';
import 'package:offline_first_sync_drift/src/internal/sql_limits.dart';
import 'package:offline_first_sync_drift/src/sync_database.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

/// Incoming foreign-key edge referencing a parent table.
@internal
typedef FkEdge = ({String child, List<(String, String)> cols, bool self});

/// Foreign-key dependency graph derived from SQLite `PRAGMA foreign_key_list`.
@internal
typedef ForeignKeyGraph = ({
  Map<String, Set<String>> parents,
  Map<String, List<FkEdge>> incoming,
});

/// Planned pull execution order after merging SQLite FKs, logical
/// [SyncConfig.pullParentsByKind], and [SyncConfig.pullBlockedByOutboxKinds].
@internal
typedef PullPlan = ({
  Map<String, Set<String>> parentsByKind,
  Map<String, List<FkEdge>> incomingByKind,
  List<String> ordered,
  List<String> unblocked,
});

/// Inspects and caches SQLite foreign-key dependencies across registered
/// tables, handles topological parent ordering, blocker-outbox checks, and
/// FK-safe child-before-parent table clearing.
@internal
final class SyncSchemaGraph {
  SyncSchemaGraph({required this._db, required this._tables});

  final SyncDatabaseMixin _db;
  final Map<String, SyncableTable<dynamic>> _tables;

  /// Single-flight cached Future preventing concurrent multi-kind syncs from
  /// stampeding `PRAGMA foreign_key_list` K^2 times on startup.
  Future<ForeignKeyGraph>? _graphFuture;

  /// Loads (and caches) the foreign-key dependency graph.
  Future<ForeignKeyGraph> load() {
    final existing = _graphFuture;
    if (existing != null) return existing;
    final future = _loadForeignKeys();
    _graphFuture = future;
    future.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_graphFuture, future)) _graphFuture = null;
      },
    );
    return future;
  }

  Future<ForeignKeyGraph> _loadForeignKeys() async {
    final byTable = {
      for (final entry in _tables.entries)
        entry.value.table.actualTableName.toLowerCase(): entry,
    };
    final parents = <String, Set<String>>{};
    final incoming = <String, List<FkEdge>>{};

    for (final child in _tables.entries) {
      final childTable = child.value.table.actualTableName;
      final fkRows = await _db
          .customSelect(
            'PRAGMA foreign_key_list(${quoteSqlIdentifier(childTable)})',
          )
          .get();
      if (fkRows.isEmpty) continue;

      final groups = <int, List<QueryRow>>{};
      for (final row in fkRows) {
        groups.putIfAbsent(row.read<int>('id'), () => []).add(row);
      }
      for (final group in groups.values) {
        group.sort((a, b) => a.read<int>('seq').compareTo(b.read<int>('seq')));
        final parent = byTable[group.first.read<String>('table').toLowerCase()];
        if (parent == null) continue;
        final isSelf = parent.key == child.key;
        if (!isSelf) {
          parents.putIfAbsent(child.key, () => {}).add(parent.key);
        }
        final pkCols = parent.value.table.$primaryKey.toList(growable: false);
        final pairs = <(String, String)>[];
        for (final row in group) {
          final seq = row.read<int>('seq');
          final toCol =
              row.readNullable<String>('to') ??
              (seq < pkCols.length ? pkCols[seq].name : null);
          if (toCol == null) {
            pairs.clear();
            break;
          }
          pairs.add((row.read<String>('from'), toCol));
        }
        if (pairs.isNotEmpty) {
          incoming.putIfAbsent(parent.key, () => []).add((
            child: childTable,
            cols: pairs,
            self: isSelf,
          ));
        }
      }
    }
    return (parents: parents, incoming: incoming);
  }

  /// Merges SQLite [fkParents] with explicit logical [configuredParents]
  /// (`SyncConfig.pullParentsByKind`), ignoring self-loops.
  static Map<String, Set<String>> mergeParents(
    Map<String, Set<String>> fkParents,
    Map<String, Set<String>> configuredParents,
  ) {
    if (configuredParents.isEmpty) return fkParents;
    if (fkParents.isEmpty) {
      return {
        for (final MapEntry(:key, :value) in configuredParents.entries)
          if (value.any((p) => p != key))
            key: {
              for (final p in value)
                if (p != key) p,
            },
      };
    }
    final merged = <String, Set<String>>{
      for (final MapEntry(:key, :value) in fkParents.entries)
        key: Set<String>.of(value),
    };
    for (final MapEntry(:key, :value) in configuredParents.entries) {
      final target = merged.putIfAbsent(key, () => <String>{});
      for (final parent in value) {
        if (parent != key) target.add(parent);
      }
    }
    return merged;
  }

  /// Orders [kinds] parent-before-child while preserving registration order
  /// for independent tables and breaking cycles safely.
  static List<String> sortByParents(
    Iterable<String> kinds,
    Map<String, Set<String>> parents,
  ) {
    final list = kinds.toList(growable: false);
    if (list.length <= 1 || parents.isEmpty) return list;
    final allowed = list.toSet();
    final visited = <String>{};
    final active = <String>{};
    final ordered = <String>[];

    void visit(String kind) {
      if (visited.contains(kind) || !active.add(kind)) return;
      for (final parent in parents[kind] ?? const <String>{}) {
        visit(parent);
      }
      active.remove(kind);
      visited.add(kind);
      if (allowed.contains(kind)) ordered.add(kind);
    }

    list.forEach(visit);
    return ordered;
  }

  /// Whether [kind] has any direct or transitive ancestor in [candidates]
  /// according to [parentsByKind].
  static bool hasAncestorIn(
    String kind,
    Map<String, Set<String>> parentsByKind,
    Set<String> candidates,
  ) {
    if (parentsByKind.isEmpty || candidates.isEmpty) return false;
    final direct = parentsByKind[kind];
    if (direct == null || direct.isEmpty) return false;
    final visited = <String>{kind};
    final stack = <String>[...direct];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (!visited.add(current)) continue;
      if (candidates.contains(current)) return true;
      if (parentsByKind[current] case final next?) stack.addAll(next);
    }
    return false;
  }

  /// Returns the subset of [pullKinds] whose own and transitive ancestor
  /// blocker outbox kinds ([rules]) currently have no queued non-stuck ops.
  ///
  /// Uses a CTE with correlated `EXISTS` so SQLite short-circuits on the first
  /// matching row per blocker kind via `idx_sync_outbox_kind_entity`.
  Future<List<String>> unblockedPullKinds(
    List<String> pullKinds, {
    required Map<String, Set<String>> rules,
    required int maxOutboxTryCount,
    Map<String, Set<String>> parentsByKind = const {},
  }) async {
    if (rules.isEmpty || pullKinds.isEmpty) return pullKinds;

    Set<String> lineageOf(String kind) {
      final out = <String>{kind};
      final stack = <String>[kind];
      while (stack.isNotEmpty) {
        for (final parent
            in parentsByKind[stack.removeLast()] ?? const <String>{}) {
          if (out.add(parent)) stack.add(parent);
        }
      }
      return out;
    }

    final lineages = {for (final kind in pullKinds) kind: lineageOf(kind)};
    final blockers = <String>{
      for (final lineage in lineages.values)
        for (final kind in lineage) ...?rules[kind],
    };
    if (blockers.isEmpty) return pullKinds;

    final sortedBlockers = blockers.toList(growable: false)..sort();
    final active = <String>{};
    // Reserve 1 SQL variable for `try_count < ?`.
    for (final chunk in sortedBlockers.slices(maxSqlVariables - 1)) {
      final valuesSql = List.filled(chunk.length, '(?)').join(', ');
      final rows = await _db
          .customSelect(
            'WITH blockers(${TableColumns.kind}) AS (VALUES $valuesSql) '
            'SELECT ${TableColumns.kind} FROM blockers '
            'WHERE EXISTS ('
            'SELECT 1 FROM ${TableNames.syncOutbox} o '
            'WHERE o.${TableColumns.kind} = blockers.${TableColumns.kind} '
            'AND o.${TableColumns.tryCount} < ?)',
            variables: [
              for (final k in chunk) Variable.withString(k),
              Variable.withInt(maxOutboxTryCount),
            ],
          )
          .get();
      for (final row in rows) {
        active.add(row.read<String>(TableColumns.kind));
      }
    }
    if (active.isEmpty) return pullKinds;

    return [
      for (final kind in pullKinds)
        if (!lineages[kind]!.any(
          (k) => rules[k]?.any(active.contains) ?? false,
        ))
          kind,
    ];
  }

  /// Plans parent-before-child pull ordering and unblocked kinds for
  /// [pullKinds], loading the SQLite FK graph only when needed.
  Future<PullPlan> planPull(
    Set<String> pullKinds, {
    required SyncConfig config,
    bool needIncoming = false,
  }) async {
    final needFk =
        needIncoming ||
        pullKinds.length > 1 ||
        config.pullBlockedByOutboxKinds.isNotEmpty;
    final fk = needFk
        ? await load()
        : (
            parents: const <String, Set<String>>{},
            incoming: const <String, List<FkEdge>>{},
          );
    final parentsByKind = mergeParents(fk.parents, config.pullParentsByKind);
    final ordered = sortByParents(pullKinds, parentsByKind);
    final unblocked = await unblockedPullKinds(
      ordered,
      rules: config.pullBlockedByOutboxKinds,
      maxOutboxTryCount: config.maxOutboxTryCount,
      parentsByKind: parentsByKind,
    );
    return (
      parentsByKind: parentsByKind,
      incomingByKind: fk.incoming,
      ordered: ordered,
      unblocked: unblocked,
    );
  }

  /// Clears synced rows in child-before-parent order, preserving rows with
  /// queued outbox ops and any ancestor rows still referenced by them (plus
  /// leaf-first passes for self-FK hierarchies under `ON DELETE RESTRICT`).
  Future<void> clearSyncedRows(
    List<String> orderedKinds,
    Map<String, List<FkEdge>> incomingByKind,
  ) async {
    for (final kind in orderedKinds.reversed) {
      final table = _tables[kind]!;
      final name = table.table.actualTableName;
      final idColumn = table.entityIdColumn;
      final incoming = incomingByKind[kind] ?? const <FkEdge>[];
      if (idColumn == null && incoming.isEmpty) {
        await _db.clearSyncableTables([name]);
        continue;
      }

      final quotedTable = quoteSqlIdentifier(name);
      final whereParts = <String>[
        if (idColumn != null)
          '${quoteSqlIdentifier(idColumn.name)} NOT IN '
              '(SELECT ${TableColumns.entityId} FROM ${TableNames.syncOutbox} '
              'WHERE ${TableColumns.kind} = ?)',
        for (final fk in incoming)
          'NOT EXISTS (SELECT 1 FROM ${quoteSqlIdentifier(fk.child)} AS _fk '
              'WHERE ${fk.cols.map((pair) => '_fk.${quoteSqlIdentifier(pair.$1)} = $quotedTable.${quoteSqlIdentifier(pair.$2)}').join(' AND ')})',
      ];
      final sql = 'DELETE FROM $quotedTable WHERE ${whereParts.join(' AND ')}';
      final variables = [if (idColumn != null) Variable.withString(kind)];
      final hasSelfFk = incoming.any((fk) => fk.self);
      do {
        final deleted = await _db.customUpdate(
          sql,
          variables: variables,
          updates: {table.table},
          updateKind: UpdateKind.delete,
        );
        if (!hasSelfFk || deleted == 0) break;
      } while (true);
    }
  }
}
