import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

String? _poisonTitle(Article row) => row.id == 'poison'
    ? throw StateError('cannot read this one')
    : row.headline;

void main() {
  late TestDatabase db;

  setUp(() {
    db = openDatabase();
  });

  /// Everything the stream said, newest last.
  List<IndexState> watch(SearchEngine<TestDatabase> search) {
    final states = <IndexState>[];
    final subscription = search.watchIndexState().listen(states.add);
    addTearDown(subscription.cancel);
    return states;
  }

  test('a write shows up as queued, and indexing it as a document', () async {
    final search = engineFor(db, tables: [db.notes]);
    await search.start(userId: 'u1');
    final states = watch(search);
    await pumpEventQueue();
    expect(states.last, equals(const IndexState()));

    await putNote(db, id: 'n1', title: 'a note');
    await pumpEventQueue();

    expect(
      states.last.queued,
      equals(1),
      reason: 'a trigger queued it, which drift cannot see by itself',
    );

    await search.indexNow();
    await pumpEventQueue();

    expect(states.last.queued, isZero);
    expect(states.last.documents, equals(1));
    expect(states.last.isUpToDate, isTrue);
  });

  test('it moves while a pass works through its batches', () async {
    final search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(batchSize: 2),
    );
    await search.start(userId: 'u1');
    for (var i = 0; i < 6; i++) {
      await putNote(db, id: 'n$i', title: 'note number $i');
    }
    final states = watch(search);
    await pumpEventQueue();

    await search.indexNow();
    await pumpEventQueue();

    expect(
      states.any((state) => state.isIndexing),
      isTrue,
      reason: 'a pass that is running is part of the state',
    );
    expect(
      states.map((state) => state.documents).toSet(),
      containsAll(<int>[0, 6]),
      reason: 'the count grows with the batches',
    );
    expect(states.last.isIndexing, isFalse);
  });

  test('a document that gave up is counted as stuck', () async {
    final search = engineFor(
      db,
      tables: [
        db.notes,
        articlesOf(db, title: _poisonTitle),
      ],
    );
    await search.start(userId: 'u1');
    await putArticle(db, id: 'poison', headline: 'unreadable');
    final states = watch(search);

    for (var attempt = 0; attempt < quiet.maxTryCount; attempt++) {
      await search.indexNow();
    }
    await pumpEventQueue();

    expect(states.last.stuck, equals(1));
    expect(states.last.queued, isZero, reason: 'a stuck row is not waiting');
  });

  test('a document waiting for its content is counted as such', () async {
    final search = engineFor(
      db,
      tables: [
        notesWithContent(
          db,
          content: (note) async => throw const SearchRetryLater('the text'),
        ),
      ],
    );
    await search.start(userId: 'u1');
    await putNote(db, id: 'n1', title: 'a note');
    final states = watch(search);

    await search.indexNow();
    await pumpEventQueue();

    expect(states.last.documents, equals(1));
    expect(states.last.contentPending, equals(1));
  });

  test('it follows the signed-in user and is empty while nobody is', () async {
    final search = engineFor(db, tables: [db.notes]);
    await putNote(db, id: 'n1', userId: 'u1', title: 'a note of u1');
    await search.start(userId: 'u1');
    await search.indexNow();
    final states = watch(search);
    await pumpEventQueue();
    expect(states.last.documents, equals(1));

    await search.start(userId: 'u2');
    await pumpEventQueue();
    expect(states.last.documents, isZero, reason: 'u2 has nothing indexed');

    await search.stop();
    await pumpEventQueue();
    expect(states.last, equals(const IndexState()));
  });
}
