// Search as the user types, and results that follow the index.
import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/hook_transport.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

/// Counts what reaches SQLite.
class _Selects extends QueryInterceptor {
  int selects = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return super.runSelect(executor, statement, args);
  }
}

/// Waits long enough for the debounce and the throttle of these tests.
Future<void> settle([int rounds = 8]) async {
  for (var i = 0; i < rounds; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await pumpEventQueue();
  }
}

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  group('results(input)', () {
    late StreamController<String> input;

    setUp(() {
      input = StreamController<String>();
      addTearDown(input.close);
    });

    test('waits for the typing to stop', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'foxes');
      await search.indexNow();
      final seen = <SearchResults>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(milliseconds: 20))
          .listen(seen.add);
      addTearDown(subscription.cancel);

      input
        ..add('f')
        ..add('fo')
        ..add('fox');
      await settle();

      expect(seen, hasLength(1), reason: 'one search, not three');
      expect(seen.single.hits.map((hit) => hit.id), equals(['n1']));
      expect(seen.single.query.text, equals('fox'));
    });

    test('an older, slower query never overwrites a newer result', () async {
      final search = engineFor(
        db,
        tables: [db.notes],
        transport: HookTransport(
          DriftFtsSearchTransport(db),
          onSearch: (query) async {
            if (query.text == 'first') {
              await Future<void>.delayed(const Duration(milliseconds: 60));
            }
          },
        ),
      );
      await search.start(userId: 'u1');
      await putNote(db, id: 'first', title: 'first note');
      await putNote(db, id: 'second', title: 'second note');
      await search.indexNow();
      final seen = <String>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(milliseconds: 5))
          .listen((results) => seen.add(results.query.text));
      addTearDown(subscription.cancel);

      input.add('first');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      input.add('second');
      await settle();

      expect(seen, equals(['second']));
    });

    test('a document indexed after the text was typed shows up without '
        'retyping', () async {
      final search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(watchThrottle: const Duration(milliseconds: 10)),
      );
      await search.start(userId: 'u1');
      final seen = <int>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(milliseconds: 5))
          .listen((results) => seen.add(results.total));
      addTearDown(subscription.cancel);

      input.add('foxes');
      await settle();
      expect(seen.last, isZero, reason: 'nothing is indexed yet');

      // What a bulk load looks like to someone who has already typed.
      await putNote(db, id: 'n1', title: 'a note about foxes');
      await search.indexNow();
      await settle();

      expect(seen.last, equals(1));
    });

    test('a bulk load of another kind does not re-run it', () async {
      final counter = _Selects();
      final watched = TestDatabase(
        NativeDatabase.memory().interceptWith(counter),
      );
      addTearDown(watched.close);
      final search = engineFor(
        watched,
        tables: [watched.notes, watched.tags],
        config: quiet.copyWith(
          batchSize: 10,
          watchThrottle: const Duration(milliseconds: 10),
        ),
      );
      await search.start(userId: 'u1');
      final seen = <SearchResults>[];
      final subscription = search
          .results(
            input.stream,
            kinds: const {'notes'},
            debounce: const Duration(milliseconds: 5),
          )
          .listen(seen.add);
      addTearDown(subscription.cancel);
      input.add('foxes');
      await settle();
      final runs = seen.length;

      await watched.batch((b) {
        b.insertAll(watched.tags, [
          for (var i = 0; i < 100; i++)
            TagsCompanion.insert(id: 't$i', label: 'tag $i about foxes'),
        ]);
      });
      await search.indexNow();
      await settle(12);

      expect(
        seen.length,
        equals(runs),
        reason: 'a live list of one kind is not woken by another kind',
      );
    });

    test('a trailing space is a query of its own', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'the meeting notes');
      await search.indexNow();
      final seen = <String>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(milliseconds: 5))
          .listen((results) => seen.add(results.query.text));
      addTearDown(subscription.cancel);

      input.add('meet');
      await settle();
      input.add('meet ');
      await settle();

      expect(
        seen,
        equals(['meet', 'meet ']),
        reason: 'the text reaches the query as it was typed',
      );
    });

    test('a query that is too short to run is answered at once', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'foxes');
      await search.indexNow();
      final seen = <SearchResults>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(seconds: 10))
          .listen(seen.add);
      addTearDown(subscription.cancel);

      input.add('fo');
      await pumpEventQueue();

      expect(seen, hasLength(1), reason: 'no debounce was waited out');
      expect(seen.single.tooShort, isTrue);
      expect(seen.single.hits, isEmpty);
    });

    test('and the third character starts a real search', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      await putNote(db, id: 'n1', title: 'foxes');
      await search.indexNow();
      final seen = <SearchResults>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(milliseconds: 5))
          .listen(seen.add);
      addTearDown(subscription.cancel);

      input.add('fo');
      await settle();
      input.add('fox');
      await settle();

      expect(seen.map((results) => results.tooShort), equals([true, false]));
      expect(seen.last.hits.map((hit) => hit.id), equals(['n1']));
    });

    test('an empty field is answered at once, with nothing', () async {
      final search = engineFor(db, tables: [db.notes]);
      await search.start(userId: 'u1');
      final seen = <SearchResults>[];
      final subscription = search
          .results(input.stream, debounce: const Duration(seconds: 10))
          .listen(seen.add);
      addTearDown(subscription.cancel);

      input.add('   ');
      await pumpEventQueue();

      expect(seen, hasLength(1));
      expect(seen.single.isEmpty, isTrue);
      expect(seen.single.took, equals(Duration.zero));
    });
  });

  group('watch', () {
    test('a bulk load of another kind does not re-run it', () async {
      final counter = _Selects();
      final watched = TestDatabase(
        NativeDatabase.memory().interceptWith(counter),
      );
      addTearDown(watched.close);
      final search = engineFor(
        watched,
        tables: [watched.notes, watched.tags],
        config: quiet.copyWith(
          batchSize: 10,
          watchThrottle: const Duration(milliseconds: 10),
        ),
      );
      await search.start(userId: 'u1');
      final seen = <SearchResults>[];
      final subscription = search
          .watch(const SearchQuery(text: 'foxes', kinds: {'notes'}))
          .listen(seen.add);
      addTearDown(subscription.cancel);
      await settle();
      final runs = seen.length;
      counter.selects = 0;

      // A hundred tags — another kind entirely.
      await watched.batch((b) {
        b.insertAll(watched.tags, [
          for (var i = 0; i < 100; i++)
            TagsCompanion.insert(id: 't$i', label: 'tag $i about foxes'),
        ]);
      });
      await search.indexNow();
      await settle(12);

      expect(
        seen.length,
        equals(runs),
        reason: 'a search of one kind is not woken by another kind',
      );
      expect(
        seen.last.total,
        isZero,
        reason: 'and it still says what it found: nothing, in notes',
      );
    });

    test('follows what appears and disappears', () async {
      final search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(watchThrottle: const Duration(milliseconds: 10)),
      );
      await search.start(userId: 'u1');
      final seen = <int>[];
      final subscription = search
          .watch(const SearchQuery(text: 'foxes'))
          .listen((results) => seen.add(results.total));
      addTearDown(subscription.cancel);
      await settle();

      await putNote(db, id: 'n1', title: 'a note about foxes');
      await search.indexNow();
      await settle();
      expect(seen.last, equals(1));

      await (db.delete(db.notes)..where((t) => t.id.equals('n1'))).go();
      await search.indexNow();
      await settle();

      expect(seen.last, isZero);
      expect(seen.first, isZero, reason: 'it starts with what is there now');
    });

    test('a bulk drain does not re-run it per batch, and the last state is '
        'the real one', () async {
      final counter = _Selects();
      final watched = TestDatabase(
        NativeDatabase.memory().interceptWith(counter),
      );
      addTearDown(watched.close);
      final search = engineFor(
        watched,
        tables: [watched.notes],
        config: quiet.copyWith(
          batchSize: 10,
          watchThrottle: const Duration(milliseconds: 40),
        ),
      );
      await search.start(userId: 'u1');
      await watched.batch((b) {
        b.insertAll(watched.notes, [
          for (var i = 0; i < 100; i++)
            NotesCompanion.insert(
              id: 'n$i',
              userId: 'u1',
              title: Value('note number $i about foxes'),
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
        ]);
      });
      final seen = <int>[];
      final subscription = search
          .watch(const SearchQuery(text: 'foxes', limit: 200))
          .listen((results) => seen.add(results.total));
      addTearDown(subscription.cancel);
      await settle();

      await search.indexNow();
      await settle(12);

      expect(
        seen,
        hasLength(lessThanOrEqualTo(6)),
        reason: 'ten batches, but a throttled stream',
      );
      expect(seen.last, equals(100), reason: 'and it ends on the truth');
    });
  });

  group('watch while a pass is running', () {
    test('re-runs at most once per watchThrottleWhileIndexing during the '
        'pass, and once more when it is over', () async {
      var searches = 0;
      final transport = HookTransport(
        DriftFtsSearchTransport(db, config: quiet),
        onSearch: (_) async => searches++,
      );
      final search = engineFor(
        db,
        tables: [db.notes],
        transport: transport,
        config: quiet.copyWith(
          batchSize: 10,
          watchThrottle: const Duration(milliseconds: 5),
          // Longer than the pass: during it, no re-run at all.
          watchThrottleWhileIndexing: const Duration(seconds: 30),
        ),
      );
      await search.start(userId: 'u1');
      await db.batch((b) {
        b.insertAll(db.notes, [
          for (var i = 0; i < 100; i++)
            NotesCompanion.insert(
              id: 'n$i',
              userId: 'u1',
              title: Value('note number $i about foxes'),
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
        ]);
      });
      final seen = <int>[];
      final subscription = search
          .watch(const SearchQuery(text: 'foxes', limit: 200))
          .listen((results) => seen.add(results.total));
      addTearDown(subscription.cancel);
      await settle();
      expect(searches, equals(1), reason: 'the first answer, before the pass');

      await search.indexNow();
      await settle(12);

      expect(
        searches,
        equals(2),
        reason: 'ten batches during the pass ran no search; its end ran one',
      );
      expect(seen.last, equals(100), reason: 'and it ends on the truth');
    });
  });

  group('following the signed-in user', () {
    late SearchEngine<TestDatabase> search;

    setUp(() async {
      search = engineFor(
        db,
        tables: [db.notes],
        config: quiet.copyWith(watchThrottle: const Duration(milliseconds: 10)),
      );
      await putNote(db, id: 'mine', userId: 'u1', title: 'foxes of the first');
      await putNote(db, id: 'theirs', userId: 'u2', title: 'foxes, second');
    });

    /// Everything [results] says, as the ids of its hits.
    List<List<String>> idsOf(Stream<SearchResults> results) {
      final seen = <List<String>>[];
      final subscription = results.listen(
        (results) => seen.add([for (final hit in results.hits) hit.id]),
      );
      addTearDown(subscription.cancel);
      return seen;
    }

    test('a watch answers for the next user after a switch, and never again '
        'for the one before', () async {
      await search.start(userId: 'u1');
      await search.indexNow();
      final seen = idsOf(search.watch(const SearchQuery(text: 'foxes')));
      await settle();
      expect(seen.last, equals(['mine']));
      final before = seen.length;

      await search.start(userId: 'u2');
      await search.indexNow();
      await settle(12);

      expect(seen.skip(before), everyElement(isNot(contains('mine'))));
      expect(seen.last, equals(['theirs']));
    });

    test('a watch answers with nothing while nobody is signed in, and for '
        'whoever signs in next', () async {
      await search.start(userId: 'u1');
      await search.indexNow();
      final errors = <Object>[];
      final seen = <List<String>>[];
      final subscription = search
          .watch(const SearchQuery(text: 'foxes'))
          .listen(
            (results) => seen.add([for (final hit in results.hits) hit.id]),
            onError: errors.add,
          );
      addTearDown(subscription.cancel);
      await settle();

      await search.stop();
      await settle();
      expect(seen.last, isEmpty, reason: 'nobody is signed in');

      await search.start(userId: 'u1');
      await settle();
      expect(seen.last, equals(['mine']));
      expect(errors, isEmpty);
    });

    test('results can be built before the first start, and answer for '
        'whoever is signed in as the user types', () async {
      final input = StreamController<String>();
      addTearDown(input.close);
      final seen = idsOf(
        search.results(input.stream, debounce: const Duration(milliseconds: 5)),
      );

      input.add('foxes');
      await settle();
      expect(seen.last, isEmpty, reason: 'nobody to search for yet');

      await search.start(userId: 'u1');
      await search.indexNow();
      await settle();
      expect(seen.last, equals(['mine']));

      await search.stop();
      input.add('foxes of');
      await settle();
      expect(
        seen.last,
        isEmpty,
        reason: 'what is typed after a sign-out is answered, with nothing',
      );
    });

    test('a watch ends when the engine is disposed', () async {
      await search.start(userId: 'u1');
      await search.indexNow();
      final done = Completer<void>();
      final subscription = search
          .watch(const SearchQuery(text: 'foxes'))
          .listen(null, onDone: done.complete);
      addTearDown(subscription.cancel);
      await settle();

      search.dispose();

      await expectLater(
        done.future.timeout(const Duration(seconds: 5)),
        completes,
      );
    });
  });
}
