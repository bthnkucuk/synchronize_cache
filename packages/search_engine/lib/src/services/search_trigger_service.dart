import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/dependency_binding.dart';
import 'package:search_engine/src/internal/search_schema.dart';
import 'package:search_engine/src/internal/source_binding.dart';
import 'package:search_engine/src/tables/search_queue.dart';
import 'package:search_engine/src/tables/search_queue.drift.dart';

/// What [SearchTriggerService.reconcile] had to change.
@internal
typedef TriggerChanges = ({List<String> created, List<String> dropped});

/// Installs and reconciles the SQLite triggers that fill `search_queue`.
///
/// The triggers are why nothing is missed: they fire inside SQLite, so a
/// local write, a row a sync pulled in, a conflict resolution, raw SQL and
/// even a write from another isolate all queue the row the same way. They are
/// runtime objects, not part of the drift schema — a table recreated by a
/// migration loses its triggers, and the next `start()` puts them back.
@internal
final class SearchTriggerService {
  SearchTriggerService(this._db) : _queue = searchQueueTable(_db);

  final GeneratedDatabase _db;
  final TableInfo<SearchQueue, SearchQueueRow> _queue;

  SearchQueue get _q => _queue.asDslTable;

  /// Makes the database hold exactly the triggers [bindings] need: drops the
  /// `search_engine__…` triggers that are stale or were written by an older
  /// registration, and creates the missing ones.
  ///
  /// Idempotent — running it again reports no changes, which is what tells
  /// the second `start()` from the first.
  Future<TriggerChanges> reconcile(Iterable<SourceBinding> bindings) async {
    final expected = <String, String>{
      for (final binding in bindings) ...triggersFor(binding),
    };
    final existing = await readSearchTriggers(_db);

    final dropped = <String>[];
    for (final trigger in existing.entries) {
      if (expected[trigger.key] == trigger.value) continue;
      await dropSearchTrigger(_db, trigger.key);
      dropped.add(trigger.key);
    }

    final created = <String>[];
    for (final trigger in expected.entries) {
      if (existing[trigger.key] == trigger.value) continue;
      await _db.customStatement(trigger.value);
      created.add(trigger.key);
    }

    return (created: created, dropped: dropped);
  }

  /// The three triggers of [binding], by name.
  Map<String, String> triggersFor(SourceBinding binding) {
    final table = binding.table.actualTableName;
    final quoted = quoteIdentifier(table);
    final id = _name(binding.idColumn);
    final user = binding.userColumn;

    String queueRow(String row, {String when = '1'}) => _enqueue(
      kind: binding.kind,
      entityId: '$row.$id',
      user: user == null
          ? _text('')
          : 'IFNULL($row.${_name(user)}, ${_text('')})',
      when: when,
    );

    // A row whose id or owner changed leaves a document behind under its old
    // key; queueing the old key removes it.
    final movedAway = [
      'OLD.$id <> NEW.$id',
      if (user != null)
        'IFNULL(OLD.${_name(user)}, ${_text('')}) <> '
            'IFNULL(NEW.${_name(user)}, ${_text('')})',
    ].join(' OR ');

    // A table whose documents are built from its columns alone only has to
    // be looked at when one of those columns changed: an app that touches a
    // row for something else — a sync flag, a counter — must not pay for a
    // pass over the index. A registration with a callback stays ungated,
    // because what it reads is none of the trigger's business.
    final watched = [
      binding.idColumn,
      ?binding.userColumn,
      ?binding.titleColumn,
      ?binding.descriptionColumn,
      ?binding.scopeColumn,
      ?binding.updatedAtColumn,
      ...binding.deletedColumns,
    ];
    final gate = binding.needsRows
        ? ''
        : 'WHEN (${watched.map((column) => 'OLD.${_name(column)} IS NOT '
              'NEW.${_name(column)}').join(' OR ')}) ';

    return {
      '$triggerPrefix${table}__ai':
          'CREATE TRIGGER ${quoteIdentifier('$triggerPrefix${table}__ai')} '
          'AFTER INSERT ON $quoted BEGIN ${queueRow('NEW')}; END',
      '$triggerPrefix${table}__au':
          'CREATE TRIGGER ${quoteIdentifier('$triggerPrefix${table}__au')} '
          'AFTER UPDATE ON $quoted ${gate}BEGIN ${queueRow('NEW')}; '
          '${queueRow('OLD', when: movedAway)}; END',
      '$triggerPrefix${table}__ad':
          'CREATE TRIGGER ${quoteIdentifier('$triggerPrefix${table}__ad')} '
          'AFTER DELETE ON $quoted BEGIN ${queueRow('OLD')}; END',
      for (final dependency in binding.dependencies)
        ..._dependencyTriggers(binding, dependency),
    };
  }

  /// The three triggers that make a change to a child row re-index its
  /// parent. The queue key is the parent's, so the document that is rebuilt
  /// is the parent's document.
  Map<String, String> _dependencyTriggers(
    SourceBinding parent,
    DependencyBinding dependency,
  ) {
    final child = dependency.table.actualTableName;
    final quoted = quoteIdentifier(child);
    final parentId = _name(dependency.parentIdColumn);
    final prefix =
        '$triggerPrefix${child}__to__${parent.table.actualTableName}';

    // Whose document it is: the child's own user column when it has one, and
    // otherwise the owner of the parent row — read from it, because a child
    // that does not know its user still belongs to one.
    final parentUser = parent.userColumn;
    String owner(String row) {
      if (dependency.userColumn case final column?) {
        return 'IFNULL($row.${_name(column)}, ${_text('')})';
      }
      if (parentUser == null) return _text('');
      return 'IFNULL((SELECT ${_name(parentUser)} FROM '
          '${quoteIdentifier(parent.table.actualTableName)} WHERE '
          '${_name(parent.idColumn)} = $row.$parentId), ${_text('')})';
    }

    String queueParent(String row, {String when = '1'}) => _enqueue(
      kind: parent.kind,
      entityId: '$row.$parentId',
      user: owner(row),
      // A child that belongs to nobody has no parent document to rebuild.
      when: '$row.$parentId IS NOT NULL AND ($when)',
    );

    // The child moved (including detached to NULL): both the parent it left
    // and the one it joined have to be built again.
    final moved = [
      'OLD.$parentId IS NOT NULL AND OLD.$parentId IS NOT NEW.$parentId',
      if (dependency.userColumn case final column?)
        'IFNULL(OLD.${_name(column)}, ${_text('')}) <> '
            'IFNULL(NEW.${_name(column)}, ${_text('')})',
    ].join(' OR ');

    return {
      '${prefix}__ai':
          'CREATE TRIGGER ${quoteIdentifier('${prefix}__ai')} '
          'AFTER INSERT ON $quoted BEGIN ${queueParent('NEW')}; END',
      '${prefix}__au':
          'CREATE TRIGGER ${quoteIdentifier('${prefix}__au')} '
          'AFTER UPDATE ON $quoted BEGIN ${queueParent('NEW')}; '
          '${queueParent('OLD', when: moved)}; END',
      '${prefix}__ad':
          'CREATE TRIGGER ${quoteIdentifier('${prefix}__ad')} '
          'AFTER DELETE ON $quoted BEGIN ${queueParent('OLD')}; END',
    };
  }

  /// The statement that puts one key into the queue.
  ///
  /// A trigger body cannot take bound variables, so the kind is written as an
  /// escaped SQL string literal; everything else is a column of the row or a
  /// constant. [when] is the condition under which the row is queued at all —
  /// SQLite also needs the `WHERE` to tell `ON CONFLICT` from a join clause.
  String _enqueue({
    required String kind,
    required String entityId,
    required String user,
    String when = '1',
  }) {
    final queue = quoteIdentifier(_queue.actualTableName);
    final target = [
      _q.kind,
      _q.entityId,
      _q.userId,
      _q.seq,
      _q.enqueuedAtMs,
      _q.tryCount,
      _q.lastError,
      _q.lastTriedAtMs,
      _q.nextAttemptAtMs,
      _q.contentPending,
    ].map(_name).join(', ');
    final key = [_q.kind, _q.entityId, _q.userId].map(_name).join(', ');

    return 'INSERT INTO $queue ($target) '
        'SELECT ${_text(kind)}, $entityId, $user, '
        '(SELECT IFNULL(MAX(${_name(_q.seq)}), 0) + 1 FROM $queue), '
        '$_nowMs, 0, NULL, NULL, NULL, 0 WHERE $when '
        'ON CONFLICT ($key) DO UPDATE SET '
        '${_name(_q.seq)} = excluded.${_name(_q.seq)}, '
        '${_name(_q.enqueuedAtMs)} = excluded.${_name(_q.enqueuedAtMs)}, '
        '${_name(_q.tryCount)} = 0, '
        '${_name(_q.lastError)} = NULL, '
        '${_name(_q.lastTriedAtMs)} = NULL, '
        '${_name(_q.nextAttemptAtMs)} = NULL, '
        '${_name(_q.contentPending)} = excluded.${_name(_q.contentPending)}';
  }

  /// Milliseconds since epoch, in an expression every SQLite understands.
  static const String _nowMs =
      "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)";

  static String _name(Column<Object> column) => quoteIdentifier(column.name);

  static String _text(String value) => "'${value.replaceAll("'", "''")}'";
}
