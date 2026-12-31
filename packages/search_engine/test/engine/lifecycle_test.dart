import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/statement_log.dart';
import '../support/test_database.dart';

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  group('one index per user', () {
    test('two users whose rows share an id keep separate documents', () async {
      await putNote(
        db,
        id: 'same',
        userId: 'u1',
        title: 'note of the first user',
      );
      await putNote(
        db,
        id: 'same',
        userId: 'u2',
        title: 'note of the second user',
      );
      final search = engineFor(db);

      await search.start(userId: 'u1');
      await search.indexNow();

      expect(await hits(search, 'first user'), equals(['same']));
      expect(
        await hits(search, 'second user'),
        isEmpty,
        reason: "the other user's rows are not indexed while u1 is signed in",
      );

      await search.start(userId: 'u2');
      await search.indexNow();

      expect(await hits(search, 'second user'), equals(['same']));
      expect(
        await hits(search, 'first user', userId: 'u1'),
        equals(['same']),
        reason: 'the first user keeps the documents that were built for them',
      );
    });

    test("a write to another user's row waits for that user", () async {
      final search = engineFor(db);
      await search.start(userId: 'u1');

      await putNote(db, id: 'n2', userId: 'u2', title: 'for the other user');

      expect((await search.indexNow()).isEmpty, isTrue);
      expect(await queued(db), hasLength(1));

      await search.start(userId: 'u2');
      await search.indexNow();
      expect(await hits(search, 'other user'), equals(['n2']));
    });
  });

  test('an app without accounts starts without a user id', () async {
    await putTag(db, id: 't1', label: 'a shared tag');
    await putNote(db, id: 'n1', userId: '', title: 'a note without an owner');
    await putNote(db, id: 'n2', title: 'a note of a signed-in user');
    final search = engineFor(db, tables: [db.notes, db.tags]);

    await search.start();
    await search.indexNow();

    expect(search.userId, isEmpty, reason: "'' is the shared scope");
    expect(await hits(search, 'shared tag'), equals(['t1']));
    expect(await hits(search, 'without an owner'), equals(['n1']));
    expect(
      await hits(search, 'signed-in user'),
      isEmpty,
      reason: 'a row with an owner waits for that owner',
    );
  });

  group('backfill', () {
    test('rows that existed before the first start are indexed', () async {
      await putNote(db, id: 'n1', title: 'written before sign-in');
      await putTag(db, id: 't1', label: 'also written before');
      final search = engineFor(db);

      await search.start(userId: 'u1');
      await search.indexNow();

      expect(await hits(search, 'before sign-in'), equals(['n1']));
      expect(await hits(search, 'also written'), equals(['t1']));
    });

    test('a second start does not queue everything again', () async {
      await putNote(db, id: 'n1', title: 'already indexed');
      final search = engineFor(db);
      await search.start(userId: 'u1');
      await search.indexNow();
      expect(await queued(db), isEmpty);

      await search.start(userId: 'u1');

      expect(await queued(db), isEmpty);
    });

    test('a bumped indexVersion builds every document again', () async {
      await putNote(db, id: 'n1', title: 'the real title');
      final first = engineFor(db);
      await first.start(userId: 'u1');
      await first.indexNow();

      // A document of the old version, as an earlier release of the app would
      // have left it behind.
      await first.transport.writeAll([
        const SearchUpsert(
          SearchDocument(
            originalId: 'n1',
            userId: 'u1',
            kind: 'notes',
            title: 'a stale title',
            description: '',
            content: '',
          ),
          keepContent: false,
        ),
      ]);
      expect(await hits(first, 'stale'), equals(['n1']));
      first.dispose();

      final second = engineFor(db, config: quiet.copyWith(indexVersion: 2));
      await second.start(userId: 'u1');
      await second.indexNow();

      expect(await hits(second, 'stale'), isEmpty);
      expect(await hits(second, 'real title'), equals(['n1']));
    });

    test(
      'documents of a kind that is no longer registered disappear',
      () async {
        await putNote(db, id: 'n1', title: 'kept note');
        await putTag(db, id: 't1', label: 'dropped tag');
        final first = engineFor(db);
        await first.start(userId: 'u1');
        await first.indexNow();
        expect(await hits(first, 'dropped'), equals(['t1']));
        first.dispose();

        final second = engineFor(db, tables: [db.notes]);
        await second.start(userId: 'u1');

        expect(await hits(second, 'dropped'), isEmpty);
        expect(await hits(second, 'kept'), equals(['n1']));
        expect(
          (await triggersOf(db)).map((t) => t.name),
          isNot(contains('search_engine__tags__ai')),
          reason: 'the triggers of a kind that is gone go with it',
        );
      },
    );

    test('pre-existing shared rows in a user-scoped table are backfilled on '
        'start', () async {
      await putNote(db, id: 'shared-1', userId: '', title: 'shared zebra note');
      await putNote(db, id: 'u1-1', userId: 'u1', title: 'private zebra note');

      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await search.indexNow();

      final results = await search.search(const SearchQuery(text: 'zebra'));
      expect(
        results.hits.map((h) => h.id),
        unorderedEquals(['shared-1', 'u1-1']),
      );
    });

    test(
      'start() with multiple tables queries search_state at most once',
      () async {
        final log = StatementLog();
        final watched = TestDatabase(
          NativeDatabase.memory().interceptWith(log),
        );
        addTearDown(watched.close);

        final search = engineFor(watched, tables: allTables(watched));
        await watched.select(watched.searchState).get();
        log.reset();

        await search.start(userId: 'u1');

        expect(
          log.count((sql) => sql.contains('FROM "search_state"')),
          lessThanOrEqualTo(1),
        );
      },
    );
  });

  group('start, stop and dispose', () {
    test('the last of two overlapping starts is the one that counts', () async {
      await putNote(db, id: 'n1', userId: 'u1', title: 'first user note');
      await putNote(db, id: 'n2', userId: 'u2', title: 'second user note');
      final search = engineFor(db);

      final starting = search.start(userId: 'u1');
      await search.start(userId: 'u2');
      await starting;

      expect(search.userId, equals('u2'));
      await search.indexNow();
      expect(await hits(search, 'second user'), equals(['n2']));
      expect(await hits(search, 'first user', userId: 'u1'), isEmpty);
    });

    test('a stop that overlaps a start leaves the engine stopped', () async {
      final search = engineFor(db);

      final starting = search.start(userId: 'u1');
      final stopping = search.stop();
      await Future.wait([starting, stopping]);

      expect(search.userId, isNull);
      expect(search.indexNow, throwsStateError);
    });

    test('indexNow before start says which call is missing', () async {
      final search = engineFor(db);

      expect(
        search.indexNow,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('start(userId'),
          ),
        ),
      );
    });

    test('a pass that is running stops at the next batch when the engine is '
        'disposed', () async {
      late final SearchEngine<TestDatabase> search;
      var disposed = false;
      search = engineFor(
        db,
        config: quiet.copyWith(batchSize: 2),
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          onUpsertText: (_) async {
            if (disposed) return;
            disposed = true;
            search.dispose();
          },
        ),
      );
      await search.start(userId: 'u1');
      for (var i = 0; i < 6; i++) {
        await putNote(db, id: 'n$i', title: 'note number $i');
      }

      final stats = await search.indexNow();

      expect(stats.indexed, equals(2), reason: 'only the batch it was on');
      expect(
        await queued(db),
        hasLength(4),
        reason: 'the rest is still queued for the next engine',
      );
    });

    test('a sign-out during a pass waits for its batch, not for the rest of '
        'the queue', () async {
      late final SearchEngine<TestDatabase> search;
      Future<void>? stopping;
      search = engineFor(
        db,
        config: quiet.copyWith(batchSize: 2),
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          // Not awaited here: the sign-out waits for this very pass.
          onUpsertText: (_) async {
            stopping ??= search.stop();
          },
        ),
      );
      await search.start(userId: 'u1');
      for (var i = 0; i < 6; i++) {
        await putNote(db, id: 'n$i', title: 'note number $i');
      }

      final stats = await search.indexNow();
      await stopping;

      expect(stats.indexed, equals(2), reason: 'only the batch it was on');
      expect(await queued(db), hasLength(4), reason: 'the rest waits for u1');
      expect(search.userId, isNull);
    });

    test('every call after dispose says the engine was disposed', () async {
      final search = engineFor(db);
      await search.start(userId: 'u1');

      search.dispose();

      final disposed = throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('disposed'),
        ),
      );
      expect(() => search.start(userId: 'u1'), disposed);
      expect(search.stop, disposed);
      expect(search.indexNow, disposed);
      expect(search.dispose, returnsNormally, reason: 'dispose is idempotent');
    });
  });

  group('wake-ups', () {
    test(
      'a write is indexed on its own once the debounce has passed',
      () async {
        final search = engineFor(
          db,
          config: quiet.copyWith(
            indexDebounce: const Duration(milliseconds: 5),
          ),
        );
        await search.start(userId: 'u1');

        await putNote(db, id: 'n1', title: 'nobody asked for this');

        await eventually(
          () async => (await hits(search, 'nobody asked')).isNotEmpty,
          reason: 'the write should have woken the engine up',
        );
      },
    );

    test('a stopped engine does not index anything', () async {
      final search = engineFor(
        db,
        config: quiet.copyWith(indexDebounce: const Duration(milliseconds: 5)),
      );
      await search.start(userId: 'u1');
      await search.stop();

      await putNote(db, id: 'n1', title: 'written while signed out');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(await queued(db), hasLength(1));
      expect(
        await db.select(db.searchLookup).get(),
        isEmpty,
        reason: 'nothing may be indexed while no user is attached',
      );
    });
  });
}
