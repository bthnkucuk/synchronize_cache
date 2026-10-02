// Text a SyncWriter writes must be valid UTF-16 (edge-cases round, SZ5 /
// P36): half of a surrogate pair — a string cut by code units through an
// emoji — is U+FFFD once SQLite has it (UTF-8), on this device and every
// other, while the server keeps it as sent. The writer refuses it, naming the
// field, before anything is written.
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

import '../fixtures/test_database.dart';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase());
  tearDown(() => db.close());

  SyncEntityWriter<TestItem, TestDatabase> writer() => db.syncWriter().forTable(
    SyncableTable<TestItem>(
      kind: 'test_item',
      table: db.testItems,
      fromJson: TestItem.fromJson,
      toJson: (item) => item.toJson(),
      toInsertable: (item) => item.toInsertable(),
      getId: (item) => item.id,
      getUpdatedAt: (item) => item.updatedAt,
    ),
  );

  TestItem item(String name, {String id = 'a'}) =>
      TestItem(id: id, name: name, updatedAt: DateTime.utc(2026, 5, 1));

  Future<(int, int)> counts() async => (
    (await db.select(db.testItems).get()).length,
    (await db.takeOutbox()).length,
  );

  TypeMatcher<ArgumentError> refusedNaming(String field) => isA<ArgumentError>()
      .having((e) => e.name, 'name', field)
      .having((e) => '${e.message}', 'message', contains('valid UTF-16'));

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

  test('whole emoji, joiners, skin tones, other scripts, controls and a NUL '
      'are written as they are', () async {
    const names = [
      '👍🏽 thumbs up',
      '👨‍👩‍👧‍👦 a family',
      'שלום עולם',
      'mark‏ RLM ‎ LRM',
      'tab\there\nnew line\r',
      'before\u0000after',
      '😀',
    ];
    for (final (i, name) in names.indexed) {
      await writer().insertAndEnqueue(item(name, id: 'n$i'));
    }

    final rows = await db.select(db.testItems).get();
    expect([for (final row in rows) row.name], names);
  });
}
