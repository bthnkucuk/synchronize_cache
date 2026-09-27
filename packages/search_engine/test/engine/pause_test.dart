import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

void main() {
  late TestDatabase db;
  late SearchEngine<TestDatabase> search;

  setUp(() async {
    db = openDatabase();
    search = engineFor(
      db,
      tables: [db.notes],
      config: quiet.copyWith(indexDebounce: const Duration(milliseconds: 5)),
    );
    await search.start(userId: 'u1');
  });

  test('nothing is indexed while paused, and everything after', () async {
    search.pause();
    await putNote(db, id: 'n1', title: 'written while paused');
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(search.isPaused, isTrue);
    expect(await queued(db), hasLength(1), reason: 'the triggers keep going');
    expect(await hits(search, 'while paused'), isEmpty);

    search.resume();
    await eventually(
      () async => (await hits(search, 'while paused')).isNotEmpty,
      reason: 'resume wakes a pass up',
    );
    expect(search.isPaused, isFalse);
  });

  test('withoutIndexing pauses around its body, whatever it does', () async {
    await search.withoutIndexing(() async {
      await putNote(db, id: 'n1', title: 'bulk import');
      expect(search.isPaused, isTrue);
    });

    expect(search.isPaused, isFalse);
    await search.indexNow();
    expect(await hits(search, 'bulk import'), equals(['n1']));
  });

  test('withoutIndexing resumes when its body throws', () async {
    await expectLater(
      search.withoutIndexing(() async => throw StateError('the import failed')),
      throwsStateError,
    );

    expect(search.isPaused, isFalse);
  });

  test('pauses nest, and only the last resume counts', () async {
    search.pause();
    await search.withoutIndexing(() async {
      expect(search.isPaused, isTrue);
    });
    expect(search.isPaused, isTrue, reason: 'the outer pause is still on');

    search.resume();
    expect(search.isPaused, isFalse);
  });

  test('a resume without a pause changes nothing', () {
    search.resume();

    expect(search.isPaused, isFalse);
  });

  test('indexNow says that indexing is paused', () async {
    search.pause();

    expect(
      search.indexNow,
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('paused'),
        ),
      ),
    );
  });

  test('the state says so too', () async {
    final states = <IndexState>[];
    final subscription = search.watchIndexState().listen(states.add);
    addTearDown(subscription.cancel);
    await pumpEventQueue();

    search.pause();
    await pumpEventQueue();
    expect(states.last.isPaused, isTrue);

    search.resume();
    await pumpEventQueue();
    expect(states.last.isPaused, isFalse);
  });
}
