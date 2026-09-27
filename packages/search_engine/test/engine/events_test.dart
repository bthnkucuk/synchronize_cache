import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// A row whose document cannot be built — a parser that chokes on one note.
String? _poisonTitle(Article row) => row.id == 'poison'
    ? throw StateError('cannot read this one')
    : row.headline;

/// An error the app calls transient.
final class _Offline implements Exception {
  const _Offline();
  @override
  String toString() => 'offline';
}

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  test('a pass says what it started on, how far it got, and what it '
      'did', () async {
    final search = engineFor(db, config: quiet.copyWith(batchSize: 2));
    final events = recordEvents(search);
    await search.start(userId: 'u1');
    for (var i = 0; i < 5; i++) {
      await putNote(db, id: 'n$i', title: 'note number $i');
    }

    final stats = await search.indexNow();
    await pumpEventQueue();

    expect(events.whereType<IndexingStarted>().single.queued, equals(5));
    final progress = events.whereType<IndexingProgress>().toList();
    expect(progress.map((e) => e.done), equals([2, 4, 5]));
    expect(progress.last.done, equals(progress.last.total));
    final completed = events.whereType<IndexingCompleted>().single;
    expect(completed.stats, equals(stats));
    expect(completed.stats.indexed, equals(5));
  });

  test('a pass with nothing to do says nothing', () async {
    final search = engineFor(db);
    final events = recordEvents(search);
    await search.start(userId: 'u1');

    await search.indexNow();
    await pumpEventQueue();

    expect(events.whereType<IndexingStarted>(), isEmpty);
    expect(events.whereType<IndexingCompleted>(), isEmpty);
  });

  group('a document that fails says where, and whether it comes back', () {
    test('a document that cannot be built', () async {
      final search = engineFor(
        db,
        tables: [
          db.notes,
          articlesOf(db, title: _poisonTitle),
        ],
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      await putArticle(db, id: 'poison', headline: 'unreadable');

      await search.indexNow();
      await pumpEventQueue();

      final failure = events.whereType<DocumentFailedEvent>().single;
      expect(failure.kind, equals('article'));
      expect(failure.id, equals('poison'));
      expect(failure.userId, equals('u1'));
      expect(failure.stage, equals(IndexStage.build));
      expect(failure.willRetry, isTrue);
      expect(failure.isEnvironmental, isFalse);
      expect('${failure.error}', contains('cannot read this one'));
    });

    test('and stops saying so once it is stuck', () async {
      final search = engineFor(
        db,
        tables: [
          db.notes,
          articlesOf(db, title: _poisonTitle),
        ],
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      await putArticle(db, id: 'poison', headline: 'unreadable');

      for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
        await search.indexNow();
      }
      await pumpEventQueue();

      final failures = events.whereType<DocumentFailedEvent>().toList();
      expect(failures, hasLength(quiet.maxTryCount));
      expect(failures.map((e) => e.willRetry), [true, true, true, true, false]);
    });

    test('a document that cannot be written', () async {
      final search = engineFor(
        db,
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          onUpsertText: (item) async =>
              throw StateError('the index refused this one'),
        ),
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note');

      await search.indexNow();
      await pumpEventQueue();

      final failure = events.whereType<DocumentFailedEvent>().single;
      expect(failure.stage, equals(IndexStage.write));
      expect(failure.isEnvironmental, isFalse);
    });

    test('a content that the world outside owes us', () async {
      final clock = TestClock();
      final search = engineFor(
        db,
        clock: clock,
        tables: [
          notesWithContent(db, content: (note) async => throw const _Offline()),
        ],
        config: quiet.copyWith(
          isTransient: (error) => error is _Offline,
          contentGiveUpAfter: const Duration(days: 7),
        ),
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note');

      await search.indexNow();
      await pumpEventQueue();

      final failure = events.whereType<DocumentFailedEvent>().single;
      expect(failure.stage, equals(IndexStage.content));
      expect(failure.isEnvironmental, isTrue);
      expect(failure.willRetry, isTrue);

      clock.advance(const Duration(days: 8));
      await search.indexNow();
      await pumpEventQueue();

      expect(
        events.whereType<DocumentFailedEvent>().last.willRetry,
        isFalse,
        reason: 'after a week of silence it is given up on',
      );
    });
  });

  test('a pass that fails over and over stops saying so one by one', () async {
    final search = engineFor(
      db,
      tables: [
        db.notes,
        articlesOf(db, title: (row) => throw StateError('broken')),
      ],
      config: quiet.copyWith(maxFailureEventsPerDrain: 3),
    );
    final events = recordEvents(search);
    await search.start(userId: 'u1');
    for (var i = 0; i < 10; i++) {
      await putArticle(db, id: 'a$i', headline: 'unreadable $i');
    }

    final stats = await search.indexNow();
    await pumpEventQueue();

    expect(events.whereType<DocumentFailedEvent>(), hasLength(3));
    expect(
      events.whereType<IndexingFailuresSuppressed>().single.suppressed,
      equals(7),
    );
    expect(stats.failed, equals(10), reason: 'all of them are counted');
    expect(await search.getStuckDocuments(), isEmpty);
  });

  test('a pass that cannot run at all says so and still throws to its '
      'caller', () async {
    final search = engineFor(db);
    final events = recordEvents(search);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note');
    // The queue itself is unreadable now.
    await db.customStatement('DROP TABLE search_queue');

    await expectLater(search.indexNow(), throwsA(isA<Exception>()));
    await pumpEventQueue();

    expect(events.whereType<IndexingErrorEvent>(), hasLength(1));
  });

  test('a pass that is still running when the engine is disposed says '
      'nothing more', () async {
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
    final events = recordEvents(search);
    await search.start(userId: 'u1');
    for (var i = 0; i < 6; i++) {
      await putNote(db, id: 'n$i', title: 'note number $i');
    }

    await expectLater(search.indexNow(), completes);
    await pumpEventQueue();

    expect(
      events.whereType<IndexingCompleted>(),
      isEmpty,
      reason: 'the pass ended after dispose, so it says nothing',
    );
  });

  group('RebuildStarted says why', () {
    test('the first start of a user', () async {
      final search = engineFor(db, tables: [db.notes, db.tags]);
      final events = recordEvents(search);

      await search.start(userId: 'u1');
      await pumpEventQueue();

      final rebuild = events.whereType<RebuildStarted>().single;
      expect(rebuild.reason, equals(RebuildReason.firstStart));
      expect(rebuild.kinds, equals({'notes', 'tags'}));
    });

    test('a bumped indexVersion', () async {
      final first = engineFor(db, tables: [db.notes]);
      await first.start(userId: 'u1');
      first.dispose();

      final second = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(indexVersion: 2),
      );
      final events = recordEvents(second);
      await second.start(userId: 'u1');
      await pumpEventQueue();

      expect(
        events.whereType<RebuildStarted>().single.reason,
        equals(RebuildReason.indexVersion),
      );
    });

    test('a rebuild somebody asked for', () async {
      final search = engineFor(db, tables: [db.notes, db.tags]);
      await search.start(userId: 'u1');
      final events = recordEvents(search);

      await search.rebuild(kinds: const {'notes'});
      await pumpEventQueue();

      final rebuild = events.whereType<RebuildStarted>().single;
      expect(rebuild.reason, equals(RebuildReason.manual));
      expect(rebuild.kinds, equals({'notes'}));
    });
  });
}
