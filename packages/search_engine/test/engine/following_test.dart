import 'dart:async';

import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import '../support/test_database.dart';

void main() {
  late TestDatabase db;
  late StreamController<String?> userIds;

  setUp(() {
    db = openDatabase();
    // Synchronous, so a test can put two sign-ins on it the way an auth
    // stream that already knows the answer would.
    userIds = StreamController<String?>(sync: true);
    addTearDown(userIds.close);
  });

  test('a user id starts, a null stops, and the last word counts', () async {
    final search = engineFor(db, tables: [db.notes]);
    final following = search.followUser(userIds.stream);
    addTearDown(following.cancel);

    userIds.add('u1');
    await pumpEventQueue();
    expect(search.userId, equals('u1'));

    userIds.add('u2');
    await pumpEventQueue();
    expect(search.userId, equals('u2'));

    userIds.add(null);
    await pumpEventQueue();
    expect(search.userId, isNull);
  });

  test('two sign-ins that arrive together start only the later one', () async {
    await putNote(db, id: 'n1', userId: 'u1', title: 'a note of the first');
    await putNote(db, id: 'n2', userId: 'u2', title: 'a note of the second');
    final search = engineFor(db, tables: [db.notes]);
    final following = search.followUser(userIds.stream);
    addTearDown(following.cancel);

    userIds
      ..add('u1')
      ..add('u2');
    await pumpEventQueue();

    expect(search.userId, equals('u2'));
    expect(
      (await queued(db)).map((row) => row.userId),
      everyElement(equals('u2')),
      reason: 'the first user was never backfilled',
    );
    expect(
      (await db.select(db.searchState).get()).map((state) => state.userId),
      isNot(contains('u1')),
    );
  });

  test('the same user twice is one start', () async {
    await putNote(db, id: 'n1', userId: 'u1', title: 'a note');
    final search = engineFor(db, tables: [db.notes]);
    final following = search.followUser(userIds.stream);
    addTearDown(following.cancel);

    userIds.add('u1');
    await pumpEventQueue();
    await search.indexNow();
    expect(await queued(db), isEmpty);

    // Makes a second start visible: without what it remembers about this
    // user, one would queue every row again.
    await (db.delete(db.searchState)..where((t) => t.userId.equals('u1'))).go();
    userIds.add('u1');
    await pumpEventQueue();

    expect(
      await queued(db),
      isEmpty,
      reason: 'a second start would have queued every row again',
    );
  });

  test('a start that fails is reported, not thrown into the void', () async {
    final search = engineFor(db, tables: [db.notes]);
    final events = recordEvents(search);
    final following = search.followUser(userIds.stream);
    addTearDown(following.cancel);
    // The engine cannot reach the rows it is supposed to index any more.
    // (Its own tables are not a way to break a start: those it repairs.)
    await db.customStatement('DROP TABLE project_notes');

    userIds.add('u1');
    await pumpEventQueue();

    expect(events.whereType<IndexingErrorEvent>(), hasLength(1));
  });

  test('cancelling leaves the engine attached to whoever it was', () async {
    final search = engineFor(db, tables: [db.notes]);
    final following = search.followUser(userIds.stream);

    userIds.add('u1');
    await pumpEventQueue();
    await following.cancel();
    userIds.add(null);
    await pumpEventQueue();

    expect(search.userId, equals('u1'));
  });
}
