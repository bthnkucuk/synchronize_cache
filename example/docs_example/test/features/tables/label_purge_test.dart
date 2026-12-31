import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/tables/data/feature_repository.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/data/todo_sync.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// W9's "give up on old edits" (`FeatureRepository.purgeLabelEdits`)
/// through the package's own purge of one kind —
/// `purgeOutboxOlderThan(threshold, kinds: {labels})`, package round C —
/// rather than an ack of the operations it had listed: the labels' old
/// edits go, their newer edit and every other kind's queue stay.
void main() {
  test('it gives up the labels\' old edits by the package\'s purge of one '
      'kind: a newer label edit and an old todo stay queued', () async {
    final statements = _Statements();
    final db = AppDatabase(NativeDatabase.memory().interceptWith(statements));
    addTearDown(db.close);
    final twoMinutesAgo = DateTime.now().subtract(const Duration(minutes: 2));
    final then = FeatureRepository(
      db,
      userId: 'alice',
      clock: () => twoMinutesAgo,
    );
    final now = FeatureRepository(db, userId: 'alice');

    final old = await then.addLabel('Old', colour: 'red');
    final fresh = await now.addLabel('Fresh');
    final todo = await TodoRepository(
      db,
      todoSyncTable(db),
      userId: 'alice',
    ).create(title: 'Waits too');
    // The todo's operation, queued as long ago as the old label's.
    await db.customStatement(
      "UPDATE sync_outbox SET ts = ? WHERE kind = 'todos'",
      [twoMinutesAgo.toUtc().millisecondsSinceEpoch],
    );

    final stale = await now.staleLabelEdits();
    expect([for (final edit in stale) edit.name], ['Old']);
    statements.seen.clear();
    final gone = await now.purgeLabelEdits();

    expect(gone, 1);
    final left = await db.outbox.getEntries();
    expect(
      {for (final entry in left) '${entry.kind}/${entry.entityId}'},
      {'${FeatureKinds.labels}/${fresh.id}', 'todos/${todo.id}'},
    );
    expect(left.map((entry) => entry.entityId), isNot(contains(old.id)));
    expect(
      statements.seen.where(
        (statement) =>
            statement.startsWith('DELETE FROM sync_outbox ') &&
            statement.contains('kind IN'),
      ),
      hasLength(1),
      reason: 'the purge of one kind by its age',
    );
    expect(
      statements.seen.where(
        (statement) =>
            statement.startsWith('DELETE FROM sync_outbox ') &&
            statement.contains('op_id IN'),
      ),
      isEmpty,
      reason: 'no ack of a list of operations',
    );
  });
}

/// Every statement the database was sent.
final class _Statements extends QueryInterceptor {
  final List<String> seen = [];

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    seen.add(statement);
    return super.runDelete(executor, statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    seen.add(statement);
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    seen.add(statement);
    return super.runUpdate(executor, statement, args);
  }
}
