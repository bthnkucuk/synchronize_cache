import 'dart:io';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/database/durable_commits.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/browser_storage_model.dart';

/// QA round 3's N3, underneath: in a browser whose database lives in
/// IndexedDB, what a transaction wrote was kept only once a later statement
/// outside a transaction came ([BrowserStorageModel]); a reload before that
/// lost it. [DurableCommits] makes every outermost commit flush.
void main() {
  late Directory files;
  setUp(() => files = Directory.systemTemp.createTempSync('durable'));
  tearDown(() => files.deleteSync(recursive: true));

  Todo todo(String id) => Todo(
    id: id,
    userId: 'alice',
    title: 'Kept $id',
    updatedAt: DateTime.utc(2026, 9, 29),
  );

  Future<List<String>> afterReload(BrowserStorageModel storage) async {
    final reloaded = storage.reload();
    try {
      return [
        for (final row in await reloaded.select(reloaded.todos).get()) row.id,
      ];
    } finally {
      await reloaded.close();
    }
  }

  test('without it, the last transaction of a page is gone after a reload '
      '(what QA met)', () async {
    final storage = BrowserStorageModel(File('${files.path}/idb.sqlite'));
    final db = AppDatabase(NativeDatabase.memory().interceptWith(storage));
    addTearDown(db.close);
    await db.into(db.todos).insert(todo('outside').toInsertable());
    await db.transaction(
      () => db.into(db.todos).insert(todo('inside').toInsertable()),
    );

    expect(await afterReload(storage), ['outside']);
  });

  test('with it, every outermost commit is kept at once; a savepoint '
      'commits into its parent, and a rollback writes nothing', () async {
    final storage = BrowserStorageModel(File('${files.path}/idb.sqlite'));
    final db = AppDatabase(
      NativeDatabase.memory()
          .interceptWith(storage)
          .interceptWith(DurableCommits()),
    );
    addTearDown(db.close);
    await db.customSelect('SELECT 1').get();
    final opened = storage.flushes;

    await db.transaction(
      () => db.into(db.todos).insert(todo('one').toInsertable()),
    );
    expect(await afterReload(storage), ['one']);
    expect(storage.flushes, opened + 1, reason: 'one flush per commit');

    await db.transaction(() async {
      await db.into(db.todos).insert(todo('two').toInsertable());
      await db.transaction(
        () => db.into(db.todos).insert(todo('three').toInsertable()),
      );
    });
    expect(await afterReload(storage), ['one', 'two', 'three']);
    expect(storage.flushes, opened + 2, reason: 'the outermost commit only');

    await expectLater(
      db.transaction(() async {
        await db.into(db.todos).insert(todo('four').toInsertable());
        throw StateError('changed my mind');
      }),
      throwsStateError,
    );
    expect(await afterReload(storage), ['one', 'two', 'three']);
    expect(storage.flushes, opened + 2, reason: 'nothing to keep');
  });
}
