import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/statement_log.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// Stands in for a table whose text cannot be built for one row — a parser
/// that chokes, a file that is not there.
String? _poisonTitle(Article row) => row.id == 'poison'
    ? throw StateError('cannot read this one')
    : row.headline;

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  test('a row that arrives with an older updated_at than everything '
      'indexed is indexed too', () async {
    final search = engineFor(db);
    await search.start(userId: 'u1');
    await putNote(
      db,
      id: 'fresh',
      title: 'the newer note',
      updatedAt: DateTime.utc(2026, 5, 1),
    );
    await search.indexNow();
    expect(await hits(search, 'newer'), equals(['fresh']));

    // What a pull does: a row that was changed on another device long before
    // anything that is already in the index.
    await putNote(
      db,
      id: 'ancient',
      title: 'the older note',
      updatedAt: DateTime.utc(2020, 1, 1),
    );
    final stats = await search.indexNow();

    expect(stats.indexed, equals(1));
    expect(await hits(search, 'older'), equals(['ancient']));
  });

  group('one row cannot block the others', () {
    late SearchEngine<TestDatabase> search;

    setUp(() async {
      search = engineFor(
        db,
        tables: [
          db.notes,
          articlesOf(db, title: _poisonTitle),
        ],
      );
      await search.start(userId: 'u1');
      for (final id in ['a1', 'poison', 'z9']) {
        await putArticle(db, id: id, headline: 'article about foxes');
      }
    });

    test('the rows around a poison row are indexed', () async {
      final stats = await search.indexNow();

      expect(stats.indexed, equals(2));
      expect(stats.failed, equals(1));
      expect(await hits(search, 'foxes'), unorderedEquals(['a1', 'z9']));
    });

    test('the poison row is retried until maxTryCount, then left '
        'alone', () async {
      for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
        await search.indexNow();
      }

      final stuck = (await queued(db)).single;
      expect(stuck.entityId, equals('poison'));
      expect(stuck.tryCount, equals(quiet.maxTryCount));
      expect(stuck.lastError, contains('cannot read this one'));

      final afterwards = await search.indexNow();
      expect(afterwards.failed, equals(0), reason: 'it must not be retried');
      expect((await queued(db)).single.tryCount, equals(quiet.maxTryCount));
    });

    test('a change to the poison row gives it its attempts back', () async {
      for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
        await search.indexNow();
      }
      expect((await queued(db)).single.tryCount, equals(quiet.maxTryCount));

      await putArticle(db, id: 'poison', headline: 'rewritten');

      final queuedAgain = (await queued(db)).single;
      expect(queuedAgain.tryCount, isZero);
      expect(queuedAgain.lastError, isNull);
    });

    test(
      'a failed row waits for its backoff before the next attempt',
      () async {
        final patient = engineFor(
          db,
          tables: [
            db.notes,
            articlesOf(db, title: _poisonTitle),
          ],
          config: quiet.copyWith(backoffMin: const Duration(minutes: 1)),
        );
        await patient.start(userId: 'u1');

        await patient.indexNow();
        expect((await queued(db)).single.tryCount, equals(1));

        final second = await patient.indexNow();
        expect(second.failed, isZero);
        expect((await queued(db)).single.tryCount, equals(1));
      },
    );
  });

  test('a row that changes while it is being indexed stays queued', () async {
    var rewritten = false;
    final search = engineFor(
      db,
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        onUpsertText: (_) async {
          if (rewritten) return;
          rewritten = true;
          // Lands in the same transaction as the document that is being
          // written, so the trigger raises the queue row's seq under it.
          await (db.update(db.notes)..where((t) => t.id.equals('n1'))).write(
            const NotesCompanion(title: Value('the second version')),
          );
        },
      ),
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'the first version');

    final stats = await search.indexNow();

    // The row was queued again under the pass that was writing it, so the
    // pass took it a second time instead of dropping it with the document of
    // the version it had read.
    expect(stats.indexed, equals(2));
    expect(await hits(search, 'second version'), equals(['n1']));
    expect(await hits(search, 'first version'), isEmpty);
    expect(await queued(db), isEmpty);
  });

  test('a write that fails costs its own row and nothing else of the '
      'batch', () async {
    final search = engineFor(
      db,
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        onUpsertText: (item) async {
          if (item.originalId == 'bad') {
            throw StateError('the index refused this one');
          }
        },
      ),
    );
    await search.start(userId: 'u1');
    for (final id in ['a', 'bad', 'z']) {
      await putNote(db, id: id, title: 'note $id about foxes');
    }

    final stats = await search.indexNow();

    expect(stats.indexed, equals(2));
    expect(stats.failed, equals(1));
    expect(
      await hits(search, 'foxes'),
      unorderedEquals(['a', 'z']),
      reason: 'the batch committed what it could write',
    );
    final failed = (await queued(db)).single;
    expect(failed.entityId, equals('bad'));
    expect(failed.tryCount, equals(1));
    expect(failed.lastError, contains('refused'));
  });

  test('scope and updated_at of the row are stored with its '
      'document', () async {
    final search = engineFor(db);
    await search.start(userId: 'u1');
    final updatedAt = DateTime.utc(2026, 3, 4, 5, 6);
    await putNote(
      db,
      id: 'n1',
      title: 'in a project',
      projectId: 'project-7',
      updatedAt: updatedAt,
    );

    await search.indexNow();

    final stored = await db.select(db.searchLookup).getSingle();
    expect(stored.scope, equals('project-7'));
    expect(stored.updatedAtMs, equals(updatedAt.millisecondsSinceEpoch));
  });

  test('re-indexing a row keeps the content another pass wrote', () async {
    final search = engineFor(db);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'meeting');
    await search.indexNow();

    // What the content pass will do in the next stage.
    await search.transport.writeAll([
      const SearchUpsert(
        SearchDocument(
          originalId: 'n1',
          userId: 'u1',
          kind: 'notes',
          title: 'meeting',
          description: '',
          content: 'the full transcript of the meeting',
        ),
        keepContent: false,
      ),
    ]);

    await putNote(db, id: 'n1', title: 'meeting (renamed)');
    await search.indexNow();

    expect(await hits(search, 'renamed'), equals(['n1']));
    expect(await hits(search, 'transcript'), equals(['n1']));
  });

  test('one pass reports what it indexed and what it removed', () async {
    final search = engineFor(db);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'kept');
    await putNote(db, id: 'n2', title: 'removed later');
    await search.indexNow();

    await (db.delete(db.notes)..where((t) => t.id.equals('n2'))).go();
    await putNote(db, id: 'n3', title: 'added later');
    final stats = await search.indexNow();

    expect(stats.indexed, equals(1));
    expect(stats.removed, equals(1));
    expect(stats.failed, isZero);
    expect(stats.isEmpty, isFalse);
    expect((await search.indexNow()).isEmpty, isTrue);
  });

  test('a batch smaller than the queue is taken again until the queue is '
      'empty', () async {
    final search = engineFor(db, config: quiet.copyWith(batchSize: 2));
    await search.start(userId: 'u1');
    for (var i = 0; i < 7; i++) {
      await putNote(db, id: 'n$i', title: 'note number $i');
    }

    final stats = await search.indexNow();

    expect(stats.indexed, equals(7));
    expect(await queued(db), isEmpty);
  });

  test('a no-op update skipped by trigger WHEN runs 0 _idx segment scans and '
      '0 isIndexing flickers', () {
    fakeAsync((async) {
      final log = StatementLog();
      final watched = TestDatabase(NativeDatabase.memory().interceptWith(log));
      final search = SearchEngine(
        db: watched,
        tables: [watched.notes, watched.tags],
        config: const SearchConfig(
          indexDebounce: Duration(milliseconds: 50),
          watchThrottle: Duration(milliseconds: 10),
          backoffMin: Duration.zero,
          backoffMax: Duration.zero,
        ),
      );
      StreamSubscription<IndexState>? sub;
      try {
        unawaited(() async {
          await search.start(userId: 'u1');
          await putNote(watched, id: 'n1', title: 'steady title');
          await putTag(watched, id: 't1', label: 'steady tag');
          await search.indexNow();
        }());
        async.elapse(const Duration(seconds: 1));

        final states = <IndexState>[];
        sub = search.watchIndexState().listen(states.add);
        async.elapse(const Duration(milliseconds: 100));
        expect(states.last, equals(const IndexState(documents: 2)));
        states.clear();
        log.reset();

        var queueAfterUpdate = -1;
        unawaited(() async {
          await (watched.update(watched.notes)..where((t) => t.id.equals('n1')))
              .write(const NotesCompanion(title: Value('steady title')));
          queueAfterUpdate = (await queued(watched)).length;
        }());
        async.elapse(const Duration(seconds: 1));

        expect(queueAfterUpdate, isZero);
        expect(
          log.count((sql) => sql.contains('COUNT(DISTINCT segid)')),
          isZero,
        );
        expect(states.where((state) => state.isIndexing), isEmpty);
      } finally {
        if (sub != null) unawaited(sub.cancel());
        search.dispose();
        unawaited(watched.close());
        async.flushMicrotasks();
      }
    });
  });

  test('a single-batch drain allocates 0 Duration.zero yield timers', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 100),
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'only document');
    await pumpEventQueue();

    var zeroDelayTimers = 0;
    final stats = await runZoned(
      search.indexNow,
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, f) {
          if (duration == Duration.zero) zeroDelayTimers++;
          return parent.createTimer(zone, duration, f);
        },
      ),
    );

    expect(stats.indexed, equals(1));
    expect(zeroDelayTimers, isZero);
  });
}
