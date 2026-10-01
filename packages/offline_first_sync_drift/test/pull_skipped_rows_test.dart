// A pulled row the pull skips (`SyncConfig.skipInvalidPulledRows`, the
// default) is an error of the run: reported as the kind of error it is — one
// the app cannot read is a parse error, one the database refuses a database
// error — and counted in `SyncStats.errors`. Both used to be a
// `ParseException`, and none was counted: the docs app's log read "3
// received, 0 errors" with a 300-character title its schema refused
// (QA A-1/A-2).
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import 'fixtures/test_database.dart';

void main() {
  late TestDatabase db;
  late MockTransport transport;

  setUp(() {
    db = TestDatabase();
    transport = MockTransport();
  });

  tearDown(() => db.close());

  SyncableTable<TestItem> items() => SyncableTable<TestItem>(
    kind: 'test_item',
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  SyncableTable<Card> cards() => SyncableTable<Card>(
    kind: 'cards',
    table: db.cards,
    fromJson: Card.fromJson,
    toJson: (card) => card.toJson(),
    toInsertable: (card) => card.toInsertable(),
    getId: (card) => card.id,
    getUpdatedAt: (card) => card.updatedAt,
  );

  SyncEngine<TestDatabase> engine([List<SyncableTable<dynamic>>? tables]) {
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: tables ?? [items()],
    );
    addTearDown(engine.dispose);
    return engine;
  }

  List<SyncErrorEvent> errorsOf(SyncEngine<TestDatabase> engine) {
    final errors = <SyncErrorEvent>[];
    engine.events.listen((event) {
      if (event is SyncErrorEvent) errors.add(event);
    });
    return errors;
  }

  Map<String, Object?> row(String id, {String? name = 'a name', int s = 0}) => {
    'id': id,
    'name': ?name,
    // What a card needs besides: a row both tables can read.
    'title': 'a title',
    'body': 'a body',
    'updated_at': '2026-05-01T12:00:0$s.000Z',
    'deleted_at': null,
  };

  test(
    'a row the database refuses is a database error, named, and counted',
    () async {
      await db.customStatement(
        'CREATE UNIQUE INDEX test_items_name ON test_items (name)',
      );
      final e = engine();
      final errors = errorsOf(e);
      transport.pullResponses.addAll([
        row('a', name: 'same'),
        row('b', name: 'same', s: 1),
      ]);

      final stats = await e.sync(pushKinds: const {});

      expect((await db.select(db.testItems).get()).map((i) => i.id), ['a']);
      final error = errors.single;
      expect(error.error, isA<DatabaseException>());
      expect(error.errorInfo.category, SyncErrorCategory.database);
      expect(error.kind, 'test_item');
      expect(
        error.error.toString(),
        allOf(contains('(id b)'), contains('could not be stored')),
      );
      expect(stats.pulled, 2, reason: 'received, as before');
      expect(stats.errors, 1);
    },
  );

  test(
    'a row the app cannot read is a parse error, named, and counted',
    () async {
      final e = engine();
      final errors = errorsOf(e);
      transport.pullResponses.addAll([row('a'), row('b', name: null, s: 1)]);

      final stats = await e.sync(pushKinds: const {});

      expect((await db.select(db.testItems).get()).map((i) => i.id), ['a']);
      final error = errors.single;
      expect(error.error, isA<ParseException>());
      expect(error.errorInfo.category, SyncErrorCategory.parse);
      expect(
        error.error.toString(),
        allOf(contains('(id b)'), contains('could not be read')),
      );
      expect(stats.pulled, 2);
      expect(stats.errors, 1);
    },
  );

  test('a full resync counts them too', () async {
    await db.customStatement(
      'CREATE UNIQUE INDEX test_items_name ON test_items (name)',
    );
    transport.pullResponses.addAll([
      row('a', name: 'same'),
      row('b', name: 'same', s: 1),
      row('c', name: null, s: 2),
    ]);

    final result = await engine().fullResyncRun();

    expect(result.stats.pulled, 3);
    expect(result.stats.errors, 2);
    expect(result.hadErrors, isTrue);
    // The unreadable row is said at once, the refused one once its page is
    // committed.
    expect(result.firstError?.category, SyncErrorCategory.parse);
  });

  test('the runs of several kinds add theirs up', () async {
    // The same page for both kinds: one row each can read, one neither can.
    transport.pullResponses.addAll([row('a'), row('x', name: null, s: 1)]);
    final e = engine([items(), cards()]);
    await e.sync(); // the first sync: a full resync
    transport.pullResponses
      ..clear()
      ..addAll([row('b', s: 2), row('y', name: null, s: 3)]);
    // `y` is unreadable as a test item (no name) and readable as a card.
    final stats = await e.sync(pushKinds: const {});

    expect(stats.errors, 1);

    transport.pullResponses
      ..clear()
      ..add({'id': 'z', 'updated_at': '2026-05-01T12:00:04.000Z'});
    final both = await e.sync(pushKinds: const {});

    expect(both.errors, 2, reason: 'one per kind');
  });

  test('syncRun says them in PullStats, apart from the push\'s', () async {
    transport.pullResponses.addAll([
      row('a'),
      row('b', name: null, s: 1),
      row('c', name: null, s: 2),
    ]);
    final e = engine();
    await e.sync(); // the first sync: a full resync

    final result = await e.syncRun(pushKinds: const {});

    expect(result.pull.pulled, 3);
    expect(result.pull.errors, 2);
    expect(result.push.errors, 0);
    expect(result.stats.errors, 2);
  });
}
