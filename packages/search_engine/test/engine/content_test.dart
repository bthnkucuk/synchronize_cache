import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/services/content_service.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/statement_log.dart';
import '../support/test_database.dart';

/// An error that means nothing to the engine — a row it cannot make sense of.
final class _Broken implements Exception {
  const _Broken();
  @override
  String toString() => 'the content of this row is broken';
}

/// An error the app knows is worth retrying, without saying so through
/// [SearchRetryLater].
final class _Offline implements Exception {
  const _Offline();
  @override
  String toString() => 'offline';
}

/// Captures batched statement SQL to verify redundant writes are avoided.
final class _BatchedWriteLog extends QueryInterceptor {
  final List<String> batched = [];

  void reset() => batched.clear();

  int countBatched(bool Function(String sql) test) =>
      batched.where(test).length;

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    for (final args in statements.arguments) {
      batched.add(statements.statements[args.statementIndex]);
    }
    return super.runBatched(executor, statements);
  }
}

/// Far longer than anything here takes, far shorter than the minute of
/// `contentTimeout`: a call that has not returned by then waits for a
/// callback it should not wait for.
const Duration _patience = Duration(seconds: 5);

void main() {
  late TestDatabase db;
  late TestClock clock;

  setUp(() {
    db = openDatabase();
    clock = TestClock();
  });

  test('text the callback returns becomes searchable', () async {
    final search = engineFor(db, tables: [notesWithContent(db)]);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'meeting notes');
    await putNode(db, id: 'x1', noteId: 'n1', body: 'we agreed on rhubarb');

    await search.indexNow();

    expect(await hits(search, 'rhubarb'), equals(['n1']));
    expect(await queued(db), isEmpty);
  });

  test('a document is searchable by its title before its content is '
      'there, and by its content once it is', () async {
    var answer = false;
    final search = engineFor(
      db,
      clock: clock,
      tables: [
        notesWithContent(
          db,
          content: (note) async =>
              answer ? 'the transcript' : throw const _Offline(),
        ),
      ],
      config: quiet.copyWith(isTransient: (error) => error is _Offline),
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'an interview');

    final first = await search.indexNow();

    expect(first.indexed, equals(1));
    expect(first.failed, equals(1), reason: 'the content did not arrive');
    expect(
      await hits(search, 'interview'),
      equals(['n1']),
      reason: 'a failed content must never withhold the document',
    );
    expect(await hits(search, 'transcript'), isEmpty);

    answer = true;
    clock.advance(const Duration(minutes: 10));
    await search.indexNow();

    expect(await hits(search, 'transcript'), equals(['n1']));
    expect(await queued(db), isEmpty);
  });

  test('retrying a contentPending row updates only content without rewriting '
      'search_lookup or FTS5 text', () async {
    final log = _BatchedWriteLog();
    final watched = TestDatabase(NativeDatabase.memory().interceptWith(log));
    addTearDown(watched.close);
    var allowContent = false;

    final search = engineFor(
      watched,
      clock: clock,
      tables: [
        notesWithContent(
          watched,
          content: (note) async => allowContent
              ? 'the delayed transcript'
              : throw const SearchRetryLater('offline'),
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(watched, id: 'n1', title: 'an interview');

    final firstPass = await search.indexNow();
    expect(firstPass.indexed, equals(1));
    expect(firstPass.contentPending, equals(1));
    expect((await queued(watched)).single.contentPending, isTrue);

    allowContent = true;
    clock.advance(const Duration(minutes: 10));
    log.reset();

    await search.indexNow();

    expect(await hits(search, 'transcript'), equals(['n1']));
    expect(await queued(watched), isEmpty);
    expect(
      log.countBatched((sql) => sql.startsWith('UPDATE search_lookup SET')),
      isZero,
    );
    expect(
      log.countBatched(
        (sql) => sql.startsWith('INSERT OR REPLACE INTO global_search__'),
      ),
      isZero,
    );
    expect(
      log.countBatched(
        (sql) =>
            sql.startsWith('INSERT OR REPLACE INTO global_search__') ||
            sql.startsWith('INSERT INTO global_search__') ||
            sql.startsWith('UPDATE global_search__'),
      ),
      equals(1),
    );
  });

  group('what counts as worth retrying', () {
    Future<SearchEngine<TestDatabase>> engineThatFailsWith(Object error) async {
      final search = engineFor(
        db,
        clock: clock,
        tables: [notesWithContent(db, content: (note) async => throw error)],
        config: quiet.copyWith(isTransient: (e) => e is _Offline),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note');
      return search;
    }

    test('an error the app calls transient costs no attempt', () async {
      final search = await engineThatFailsWith(const _Offline());

      for (var attempt = 0; attempt < 3; attempt++) {
        clock.advance(const Duration(minutes: 10));
        await search.indexNow();
      }

      final row = (await queued(db)).single;
      expect(row.tryCount, isZero);
      expect(row.lastError, contains('offline'));
      expect(row.contentPending, isTrue);
    });

    test('SearchRetryLater costs no attempt either', () async {
      final search = await engineThatFailsWith(
        const SearchRetryLater('the transcript', cause: 'connection closed'),
      );

      clock.advance(const Duration(minutes: 10));
      await search.indexNow();

      final row = (await queued(db)).single;
      expect(row.tryCount, isZero);
      expect(row.lastError, contains('connection closed'));
    });

    test('a timeout costs no attempt either', () async {
      final search = await engineThatFailsWith(
        TimeoutException('the server took too long'),
      );

      clock.advance(const Duration(minutes: 10));
      await search.indexNow();

      expect((await queued(db)).single.tryCount, isZero);
    });

    test('any other error spends the budget and ends up stuck', () async {
      final search = await engineThatFailsWith(const _Broken());

      for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
        await search.indexNow();
      }

      final row = (await queued(db)).single;
      expect(row.tryCount, equals(quiet.maxTryCount));
      expect(row.lastError, contains('broken'));
      expect(
        (await search.indexNow()).failed,
        isZero,
        reason: 'a stuck document is not retried',
      );
    });

    test(
      'a transient failure is given up on after contentGiveUpAfter',
      () async {
        final search = engineFor(
          db,
          clock: clock,
          tables: [
            notesWithContent(
              db,
              content: (note) async => throw const _Offline(),
            ),
          ],
          config: quiet.copyWith(
            isTransient: (e) => e is _Offline,
            contentGiveUpAfter: const Duration(days: 7),
          ),
        );
        await search.start(userId: 'u1');
        await putNote(db, id: 'n1', title: 'a note');

        await search.indexNow();
        expect((await queued(db)).single.tryCount, isZero);

        clock.advance(const Duration(days: 8));
        await search.indexNow();

        final row = (await queued(db)).single;
        expect(
          row.tryCount,
          equals(quiet.maxTryCount),
          reason: 'a week of silence is an answer too',
        );
        expect(
          (await search.indexNow()).failed,
          isZero,
          reason: 'it must not be asked for again',
        );
      },
    );

    test('the wait before the next attempt grows with the waiting', () async {
      final search = engineFor(
        db,
        clock: clock,
        tables: [
          notesWithContent(db, content: (note) async => throw const _Offline()),
        ],
        config: const SearchConfig(
          indexDebounce: Duration(seconds: 30),
          backoffMin: Duration(minutes: 1),
          backoffMax: Duration(hours: 1),
        ).copyWith(isTransient: (e) => e is _Offline),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a note');

      await search.indexNow();
      final soon = (await queued(db)).single.nextAttemptAtMs!;
      expect(
        soon - clock.now().millisecondsSinceEpoch,
        equals(const Duration(minutes: 1).inMilliseconds),
      );

      clock.advance(const Duration(minutes: 30));
      await search.indexNow();
      final later = (await queued(db)).single.nextAttemptAtMs!;
      expect(
        later - clock.now().millisecondsSinceEpoch,
        // The queue row was stamped by SQLite, so "half an hour" is half an
        // hour plus however long this test took.
        closeTo(const Duration(minutes: 30).inMilliseconds, 5000),
      );
    });
  });

  test('no more than contentConcurrency callbacks run at once', () async {
    var running = 0;
    var highWater = 0;
    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async {
            running++;
            highWater = running > highWater ? running : highWater;
            // Long enough for the other callbacks to pile up behind it.
            await Future<void>.delayed(const Duration(milliseconds: 5));
            running--;
            return 'body-of-${note.id}';
          },
        ),
      ],
      config: quiet.copyWith(contentConcurrency: 2),
    );
    await search.start(userId: 'u1');
    for (var i = 0; i < 9; i++) {
      await putNote(db, id: 'n$i', title: 'note $i');
    }

    await search.indexNow();

    expect(highWater, equals(2));
    expect(await hits(search, 'body-of-n8'), equals(['n8']));
  });

  test('a row that changes while its content is resolved ends with the new '
      "row's content", () async {
    var first = true;
    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async {
            if (!first) return 'content of ${note.title}';
            first = false;
            // The row changes while this callback is still thinking.
            await putNote(db, id: 'n1', title: 'the second version');
            return 'content of the first version';
          },
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'the first version');

    await search.indexNow();

    expect(await hits(search, 'content of the second version'), equals(['n1']));
    expect(await hits(search, 'content of the first version'), isEmpty);
    expect(await queued(db), isEmpty);
  });

  test('content resolved for a version that is already gone is not '
      'written', () async {
    late final SearchEngine<TestDatabase> search;
    search = engineFor(
      db,
      // Stopping the engine the moment the stale content would be written
      // takes away the second chance the next pass would have had: what is
      // in the index now is what the guard decided.
      transport: HookTransport(
        DriftFtsSearchTransport(db),
        onUpsertContent: (_) async => search.dispose(),
      ),
      tables: [
        notesWithContent(
          db,
          content: (note) async {
            await putNote(db, id: 'n1', title: 'the second version');
            return 'content of the first version';
          },
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'the first version');

    await search.indexNow();

    expect(
      await hits(search, 'content of the first version', userId: 'u1'),
      isEmpty,
    );
    expect(
      (await queued(db)).single.entityId,
      equals('n1'),
      reason: 'the newer version is still queued, for the next engine',
    );
  });

  test('a deleted row never runs the callback', () async {
    var calls = 0;
    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async {
            calls++;
            return 'text';
          },
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'gone', title: 'soon deleted');
    await search.indexNow();
    expect(calls, equals(1));

    await putNote(
      db,
      id: 'gone',
      title: 'soon deleted',
      deletedAt: DateTime.utc(2026, 2, 2),
    );
    await putNote(db, id: 'hard', title: 'hard deleted');
    await search.indexNow();
    calls = 0;
    await (db.delete(db.notes)..where((t) => t.id.equals('hard'))).go();

    final stats = await search.indexNow();

    expect(stats.removed, equals(1));
    expect(calls, isZero, reason: 'there is nothing to fetch for a gone row');
  });

  test('SearchableTable.of inherits what the table already declares', () async {
    // Only `content:` is given; kind, columns and conventions come from the
    // Searchable mixin on the table.
    final search = engineFor(
      db,
      tables: [
        SearchableTable.of(db.notes, content: (note) async => 'extra text'),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(
      db,
      id: 'n1',
      title: 'from the column',
      description: 'also from a column',
      projectId: 'project-9',
    );

    await search.indexNow();

    expect(
      await hits(search, 'from the column', kinds: const {'notes'}),
      equals(['n1']),
      reason: 'the kind and the title column are the ones the mixin declares',
    );
    expect(await hits(search, 'also from a column'), equals(['n1']));
    expect(await hits(search, 'extra text'), equals(['n1']));
    final document = await db.select(db.searchLookup).getSingle();
    expect(document.kind, equals('notes'));
    expect(document.scope, equals('project-9'));
    expect(
      document.updatedAtMs,
      equals(DateTime.utc(2026, 1, 1).millisecondsSinceEpoch),
    );
  });

  group('writing what comes back', () {
    const notes = 100;
    const chunk = 20;

    Future<void> putNotes(TestDatabase db) async {
      for (var i = 0; i < notes; i++) {
        await putNote(db, id: 'n$i', title: 'note $i');
      }
    }

    test('texts are written a chunk per transaction', () async {
      final log = StatementLog();
      final watched = TestDatabase(NativeDatabase.memory().interceptWith(log));
      addTearDown(watched.close);
      final search = engineFor(
        watched,
        tables: [
          notesWithContent(
            watched,
            content: (note) async => 'the text of ${note.id}',
          ),
        ],
        config: quiet.copyWith(contentWriteChunk: chunk),
      );
      await search.start(userId: 'u1');
      await putNotes(watched);
      log.reset();

      final stats = await search.indexNow();

      expect(stats.contentResolved, equals(notes));
      expect(
        log.transactions,
        equals(1 + (notes / chunk).ceil()),
        reason: 'one for the documents, then one per chunk of texts',
      );
      expect(await hits(search, 'the text of n99'), equals(['n99']));
    });

    test('texts are written as they arrive, not once the batch has '
        'answered', () async {
      var answered = 0;
      var written = 0;
      var waiting = 0;
      final search = engineFor(
        db,
        tables: [
          notesWithContent(
            db,
            content: (note) async {
              await Future<void>.delayed(Duration.zero);
              answered++;
              waiting = answered - written > waiting
                  ? answered - written
                  : waiting;
              return 'the text of ${note.id}';
            },
          ),
        ],
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          onUpsertContent: (_) async => written++,
        ),
        config: quiet.copyWith(contentWriteChunk: chunk),
      );
      await search.start(userId: 'u1');
      await putNotes(db);

      await search.indexNow();

      expect(written, equals(notes));
      expect(
        waiting,
        lessThanOrEqualTo(2 * chunk + quiet.contentConcurrency),
        reason:
            'no more than about two chunks of text may wait in memory '
            '(at most $waiting did)',
      );
    });

    test('a content longer than maxContentLength is cut before it is '
        'written', () async {
      final search = engineFor(
        db,
        tables: [
          notesWithContent(
            db,
            content: (note) async => 'beginning ${'x' * 100} ending',
          ),
        ],
        config: quiet.copyWith(maxContentLength: 40),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'a long one');

      await search.indexNow();

      expect(await hits(search, 'beginning'), equals(['n1']));
      expect(
        await hits(search, 'ending'),
        isEmpty,
        reason: 'what is cut off is not found',
      );
      final stored = await db
          .customSelect('SELECT content FROM global_search__notes__u7531__g0')
          .getSingle();
      expect(stored.read<String>('content'), hasLength(40));
    });

    test('a cut never leaves half a character behind', () {
      const text = 'ab😀cd';

      expect(cutContent(text, 3), equals('ab'));
      expect(cutContent(text, 4), equals('ab😀'));
      expect(cutContent(text, null), equals(text));
      expect(cutContent(text, 100), equals(text));
      expect(cutContent(text, 0), isEmpty);
    });
  });

  test('a soft-deleted row keeps no document and no content', () async {
    final search = engineFor(db, tables: [notesWithContent(db)]);
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note');
    await putNode(db, id: 'x1', noteId: 'n1', body: 'searchable text');
    await search.indexNow();
    expect(await hits(search, 'searchable text'), equals(['n1']));

    await putNote(
      db,
      id: 'n1',
      title: 'a note',
      deletedAt: DateTime.utc(2026, 3, 3),
    );
    await search.indexNow();

    expect(await hits(search, 'searchable text'), isEmpty);
  });

  group('a callback that never answers', () {
    // Completed once the callback has been asked: the pass is waiting for
    // it from then on, which is when a test pulls the rug.
    late Completer<void> asked;

    setUp(() {
      asked = Completer<void>();
    });

    /// `notes` whose content comes from [answer] — a request on a socket
    /// that went silent, when nobody ever completes it.
    SearchSource waitingFor(Future<String> answer) => notesWithContent(
      db,
      content: (note) {
        if (!asked.isCompleted) asked.complete();
        return answer;
      },
    );

    test('times out: the pass ends, and the document keeps its '
        'budget', () async {
      final search = engineFor(
        db,
        tables: [waitingFor(Completer<String>().future)],
        config: quiet.copyWith(
          contentTimeout: const Duration(milliseconds: 20),
        ),
      );
      final events = recordEvents(search);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'an interview');

      final stats = await search.indexNow().timeout(_patience);
      await pumpEventQueue();

      expect(stats.indexed, equals(1));
      expect(stats.contentPending, equals(1));
      expect(
        await hits(search, 'interview'),
        equals(['n1']),
        reason: 'the title is searchable all the same',
      );
      final row = (await queued(db)).single;
      expect(row.contentPending, isTrue);
      expect(row.tryCount, isZero, reason: "a timeout is not the row's fault");
      expect(row.lastError, contains('TimeoutException'));
      final failure = events.whereType<DocumentFailedEvent>().single;
      expect(failure.isEnvironmental, isTrue);
      expect(failure.willRetry, isTrue);
    });

    for (final (leaving, leave) in [
      ('a sign-out', (SearchEngine<TestDatabase> search) => search.stop()),
      (
        'a switch to another user',
        (SearchEngine<TestDatabase> search) => search.start(userId: 'u2'),
      ),
    ]) {
      test('$leaving does not wait for it, and what it says later is not '
          'written', () async {
        final answer = Completer<String>();
        // The default contentTimeout, a minute: it is not what ends this.
        final search = engineFor(db, tables: [waitingFor(answer.future)]);
        await search.start(userId: 'u1');
        await putNote(db, id: 'n1', title: 'an interview');
        final pass = search.indexNow();
        await asked.future;

        await leave(search).timeout(_patience);

        final stats = await pass.timeout(_patience);
        expect(stats.contentPending, equals(1), reason: 'nobody waited');
        answer.complete('the transcript');
        await pumpEventQueue();
        expect(
          await hits(search, 'transcript', userId: 'u1'),
          isEmpty,
          reason: 'an answer for a user who was left is not written',
        );
        final row = (await queued(db)).single;
        expect(
          row.contentPending,
          isTrue,
          reason: 'it is asked for again when u1 is back',
        );
        expect(row.tryCount, isZero);
        expect(row.lastError, isNull, reason: 'nothing failed');
      });
    }

    test('dispose does not wait for it either', () async {
      final search = engineFor(
        db,
        tables: [waitingFor(Completer<String>().future)],
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'an interview');
      final pass = search.indexNow();
      await asked.future;

      search.dispose();

      await expectLater(pass.timeout(_patience), completes);
    });
  });
}
