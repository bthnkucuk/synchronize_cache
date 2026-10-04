// Text a SyncWriter writes must read back the same on every device:
//
// - valid UTF-16 (edge-cases round, SZ5 / P36): half of a surrogate pair — a
//   string cut by code units through an emoji — is U+FFFD once SQLite has it
//   (UTF-8), on this device and every other, while the server keeps it as
//   sent;
// - no NUL (U+0000) anywhere (P36 in a browser, 2026-10-03): SQLite keeps it,
//   but `package:sqlite3` on the web reads the text back cut at it, SQLite's
//   text functions stop at it, and a Postgres server cannot store it;
// - no byte order mark (U+FEFF) at the start: decoding UTF-8 drops it on
//   every device, while the server keeps it. One inside the text is kept.
//
// The writer refuses such text — in a payload, and in the id an operation
// addresses — naming the field, before anything is written. `db.enqueue(op)`
// takes what it is given.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  SyncableTable<TestItem> table() => SyncableTable<TestItem>(
    kind: 'test_item',
    table: db.testItems,
    fromJson: TestItem.fromJson,
    toJson: (item) => item.toJson(),
    toInsertable: (item) => item.toInsertable(),
    getId: (item) => item.id,
    getUpdatedAt: (item) => item.updatedAt,
  );

  SyncEntityWriter<TestItem, TestDatabase> writer() =>
      db.syncWriter().forTable(table());

  TestItem item(String name, {String id = 'a'}) =>
      TestItem(id: id, name: name, updatedAt: DateTime.utc(2026, 5, 1));

  Future<(int, int)> counts() async => (
    (await db.select(db.testItems).get()).length,
    (await db.takeOutbox()).length,
  );

  TypeMatcher<ArgumentError> refusedNaming(
    String field, {
    String saying = 'valid UTF-16',
  }) => isA<ArgumentError>()
      .having((e) => e.name, 'name', field)
      .having((e) => '${e.message}', 'message', contains(saying));

  TypeMatcher<ArgumentError> nulNaming(String field, {required int at}) =>
      refusedNaming(field, saying: 'Text must hold no NUL')
          .having((e) => '${e.message}', 'message', contains('U+0000'))
          .having((e) => '${e.message}', 'message', contains('index $at of'))
          .having(
            (e) => '${e.message}',
            'message',
            contains('strip control characters'),
          );

  TypeMatcher<ArgumentError> bomNaming(String field) => refusedNaming(
    field,
    saying: 'must not start with U+FEFF',
  ).having((e) => '${e.message}', 'message', contains('byte order'));

  test('half of an emoji is refused, naming the field, and nothing is '
      'written', () async {
    await expectLater(
      writer().insertAndEnqueue(item('cut here \uD83D')),
      throwsA(
        refusedNaming('name')
            .having((e) => '${e.message}', 'message', contains('U+D83D')),
      ),
    );

    expect(await counts(), (0, 0));
  });

  test('so is the other half alone, and a pair the wrong way round', () async {
    for (final name in ['\uDE00 tail', '\uDE00\uD83D']) {
      await expectLater(
        writer().insertAndEnqueue(item(name)),
        throwsA(refusedNaming('name')),
        reason: name.codeUnits.map((u) => u.toRadixString(16)).join(' '),
      );
    }
    expect(await counts(), (0, 0));
  });

  test('an edit of a row is refused the same way, and the row keeps what it '
      'had', () async {
    await writer().insertAndEnqueue(item('before'));

    await expectLater(
      writer().replaceAndEnqueue(
        item('after \uD83D'),
        baseUpdatedAt: DateTime.utc(2026, 5, 1),
      ),
      throwsA(refusedNaming('name')),
    );

    final rows = await db.select(db.testItems).get();
    expect(rows.single.name, 'before');
    expect(await counts(), (1, 1));
  });

  test('a value inside a list or a map of the payload is named by its '
      'path', () async {
    final op = UpsertOp.create(
      kind: 'test_item',
      id: 'a',
      payloadJson: {
        'id': 'a',
        'tags': ['fine', 'cut \uD83D'],
        'meta': {
          'note': {'text': '\uDE00'},
        },
      },
    );

    await expectLater(
      writer().writeAndEnqueueOp(localWrite: () async {}, op: op),
      throwsA(refusedNaming('tags[1]')),
    );
    await expectLater(
      writer().writeAndEnqueueOp(
        localWrite: () async {},
        op: UpsertOp.create(
          kind: 'test_item',
          id: 'a',
          payloadJson: {
            'id': 'a',
            'meta': {
              'note': {'text': '\uDE00'},
            },
          },
        ),
      ),
      throwsA(refusedNaming('meta.note.text')),
    );
    expect(await counts(), (0, 0));
  });

  group('a NUL', () {
    test('in a string is refused, naming the field and where it is, and '
        'nothing is written', () async {
      for (final (name, at) in [
        ('before\u0000after', 6),
        ('\u0000first', 0),
        ('last\u0000', 4),
      ]) {
        await expectLater(
          writer().insertAndEnqueue(item(name)),
          throwsA(nulNaming('name', at: at)),
          reason: name.codeUnits.map((u) => u.toRadixString(16)).join(' '),
        );
      }

      expect(await counts(), (0, 0));
    });

    test('in a list or a nested map is named by its path', () async {
      await expectLater(
        writer().writeAndEnqueueOp(
          localWrite: () async {},
          op: UpsertOp.create(
            kind: 'test_item',
            id: 'a',
            payloadJson: {
              'id': 'a',
              'tags': ['fine', 'a\u0000b'],
            },
          ),
        ),
        throwsA(nulNaming('tags[1]', at: 1)),
      );
      await expectLater(
        writer().writeAndEnqueueOp(
          localWrite: () async {},
          op: UpsertOp.create(
            kind: 'test_item',
            id: 'a',
            payloadJson: {
              'id': 'a',
              'meta': {
                'note': {'text': 'from an import\u0000\u0000'},
              },
            },
          ),
        ),
        throwsA(nulNaming('meta.note.text', at: 14)),
      );
      expect(await counts(), (0, 0));
    });

    test('in an edit is refused, and the row keeps what it had', () async {
      await writer().insertAndEnqueue(item('before'));

      await expectLater(
        writer().replaceAndEnqueue(
          item('after\u0000'),
          baseUpdatedAt: DateTime.utc(2026, 5, 1),
        ),
        throwsA(nulNaming('name', at: 5)),
      );

      final rows = await db.select(db.testItems).get();
      expect(rows.single.name, 'before');
      expect(await counts(), (1, 1));
    });
  });

  group('a byte order mark', () {
    test('at the start of a string is refused by name, and nothing is '
        'written', () async {
      await expectLater(
        writer().insertAndEnqueue(item('\uFEFFfrom a file')),
        throwsA(bomNaming('name')),
      );
      await expectLater(
        writer().writeAndEnqueueOp(
          localWrite: () async {},
          op: UpsertOp.create(
            kind: 'test_item',
            id: 'a',
            payloadJson: {
              'id': 'a',
              'lines': ['one', '\uFEFFtwo'],
            },
          ),
        ),
        throwsA(bomNaming('lines[1]')),
      );

      expect(await counts(), (0, 0));
    });

    test('inside a string is written as it is', () async {
      const name = 'zero\u200Bwidth\uFEFFBOM\uFEFF';
      await writer().insertAndEnqueue(item(name));

      final rows = await db.select(db.testItems).get();
      expect(rows.single.name, name);
      expect(await counts(), (1, 1));
    });
  });

  group('the id', () {
    for (final (what, id, refusal) in [
      ('a NUL', 'before\u0000after', 'Text must hold no NUL'),
      ('a leading byte order mark', '\uFEFFa', 'must not start with U+FEFF'),
      ('half an emoji', 'a\uD83D', 'valid UTF-16'),
    ]) {
      test('with $what is refused for an upsert and a delete, naming the '
          'id, and nothing is written', () async {
        // The payload does not carry the id: the operation's id is what is
        // read back from the outbox to address the record.
        await expectLater(
          writer().writeAndEnqueueOp(
            localWrite: () async {
              await db
                  .into(db.testItems)
                  .insert(item('row', id: 'x').toInsertable());
            },
            op: UpsertOp.create(
              kind: 'test_item',
              id: id,
              payloadJson: {'name': 'row'},
            ),
          ),
          throwsA(
            refusedNaming(
              'id',
              saying: refusal,
            ).having((e) => '${e.message}', 'message', contains('another one')),
          ),
        );
        await expectLater(
          writer().insertAndEnqueue(item('row', id: id)),
          throwsA(refusedNaming('id', saying: refusal)),
        );
        await expectLater(
          writer().enqueueDelete(id: id),
          throwsA(refusedNaming('id', saying: refusal)),
        );
        var deleted = false;
        await expectLater(
          writer().writeAndEnqueueDelete(
            localWrite: () async => deleted = true,
            id: id,
          ),
          throwsA(refusedNaming('id', saying: refusal)),
        );

        expect(deleted, isFalse);
        expect(await counts(), (0, 0));
      });
    }

    test('of any shape a URL can carry is written as it is', () async {
      const ids = ['a/b', 'a?b', 'a#b', '..', ' a b ', 'zero\uFEFFwidth'];
      for (final id in ids) {
        await writer().insertAndEnqueue(item('row', id: id));
        await writer().enqueueDelete(id: id);
      }

      final queued = await db.takeOutbox(limit: 100);
      expect({for (final op in queued) op.id}, ids.toSet());
    });
  });

  test('a row a pull brings with a NUL is stored as it comes; its next edit '
      'through the writer is refused until the NUL is stripped', () async {
    final transport = MockTransport()
      ..pullResponses.add({
        'id': 'a',
        'name': 'from\u0000a server',
        'updated_at': '2026-05-01T12:00:00.000Z',
        'deleted_at': null,
      });
    final engine = SyncEngine<TestDatabase>(
      db: db,
      transport: transport,
      tables: [table()],
    );
    addTearDown(engine.dispose);
    await engine.sync(pushKinds: const {});

    final pulled = (await db.select(db.testItems).get()).single;
    expect(pulled.name, 'from\u0000a server');

    await expectLater(
      writer().replaceAndEnqueue(pulled, baseUpdatedAt: pulled.updatedAt),
      throwsA(nulNaming('name', at: 4)),
    );
    await writer().replaceAndEnqueue(
      TestItem(
        id: 'a',
        name: pulled.name.replaceAll('\u0000', ' '),
        updatedAt: pulled.updatedAt,
      ),
      baseUpdatedAt: pulled.updatedAt,
    );
    expect((await db.select(db.testItems).get()).single.name, 'from a server');
  });

  test('db.enqueue(op) takes what it is given', () async {
    await db.enqueue(
      UpsertOp.create(
        kind: 'test_item',
        id: 'a\u0000b',
        payloadJson: {'id': 'a\u0000b', 'name': '\uFEFFx\u0000y'},
      ),
    );

    final queued = await db.takeOutbox();
    expect(queued.single.id, 'a\u0000b');
    expect((queued.single as UpsertOp).payloadJson['name'], '\uFEFFx\u0000y');
  });

  test('whole emoji, joiners, skin tones, other scripts, controls and a '
      'byte order mark inside are written as they are', () async {
    const names = [
      '👍🏽 thumbs up',
      '👨‍👩‍👧‍👦 a family',
      'שלום עולם',
      'mark‏ RLM ‎ LRM',
      'tab\there\nnew line\r',
      'bell\u0007 escape\u001B delete\u007F',
      'zero\u200Bwidth\uFEFFBOM',
      '😀',
    ];
    for (final (i, name) in names.indexed) {
      await writer().insertAndEnqueue(item(name, id: 'n$i'));
    }

    final rows = await db.select(db.testItems).get();
    expect([for (final row in rows) row.name], names);
  });
}
