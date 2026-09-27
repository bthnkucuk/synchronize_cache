// The converters where the apps use them: on drift tables, through the code
// drift_dev generates for them (test/support/test_database.drift.dart, from
// `dart run build_runner build`). The unit tests call the converters
// directly; this is what they cannot see — which converter drift_dev accepts
// on which column (DH-6), the null wrapping it adds on nullable ones, and the
// data class JSON that a sync pull and push go through.

import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:test/test.dart';

import '../support/rejection.dart';
import '../support/test_database.dart';
import '../support/test_database.drift.dart';

void main() {
  late TestDatabase db;

  setUp(() => db = TestDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  /// Row [id] as SQLite holds it: the text the converters wrote, or NULL.
  Future<Map<String, Object?>> stored(String id) async {
    final row = await db
        .customSelect(
          'SELECT * FROM documents WHERE id = ?',
          variables: [Variable(id)],
        )
        .getSingle();
    return row.data;
  }

  /// Row [id] as the app reads it.
  Future<Document> read(String id) =>
      (db.select(db.documents)..where((d) => d.id.equals(id))).getSingle();

  /// A row as a pull hands it to the data class: decoded from the wire.
  Map<String, Object?> pulled(
    String id, [
    Map<String, Object?> change = const {},
  ]) => jsonDecode(
    jsonEncode({
      'id': id,
      'meta': {
        'title': 'a',
        'nested': {
          'n': [1, null],
        },
      },
      'blocks': [
        {'type': 'p'},
        <String, Object?>{},
      ],
      'counts': [1, 2, 3],
      'tags': ['x', 'y'],
      'metaOrNull': null,
      'blocksOrNull': [
        {'a': 1},
      ],
      'countsOrNull': null,
      'tagsOrNull': <Object?>[],
      ...change,
    }),
  ) as Map<String, Object?>;

  final full = DocumentsCompanion.insert(
    id: 'full',
    meta: const Value({
      'title': 'a',
      'nested': {
        'n': [1, null],
      },
    }),
    blocks: const Value([
      {'type': 'p'},
      {},
    ]),
    counts: const Value([1, 2, 3]),
    tags: const Value(['x', 'y']),
    metaOrNull: const Value({'k': true}),
    blocksOrNull: const Value([
      {'a': 1},
    ]),
    countsOrNull: const Value([0]),
    tagsOrNull: const Value(['z']),
  );

  void expectSameRow(Document actual, Document expected) {
    expect(actual.id, expected.id);
    expect(actual.meta, equals(expected.meta));
    expect(actual.blocks, equals(expected.blocks));
    expect(actual.counts, equals(expected.counts));
    expect(actual.tags, equals(expected.tags));
    expect(actual.metaOrNull, equals(expected.metaOrNull));
    expect(actual.blocksOrNull, equals(expected.blocksOrNull));
    expect(actual.countsOrNull, equals(expected.countsOrNull));
    expect(actual.tagsOrNull, equals(expected.tagsOrNull));
  }

  group('schema', () {
    test('a JSON column can be NOT NULL (DH-6)', () async {
      expect(
        {for (final c in db.documents.$columns) c.name: c.$nullable},
        {
          'id': false,
          'meta': false,
          'blocks': false,
          'counts': false,
          'tags': false,
          'meta_or_null': true,
          'blocks_or_null': true,
          'counts_or_null': true,
          'tags_or_null': true,
        },
      );
      final sql = await db
          .customSelect(
            "SELECT sql FROM sqlite_master WHERE name = 'documents'",
          )
          .getSingle();
      expect(
        sql.read<String>('sql'),
        allOf(
          contains('"meta" TEXT NOT NULL DEFAULT \'{}\''),
          contains('"blocks" TEXT NOT NULL DEFAULT \'[]\''),
        ),
      );
    });
  });

  group('database round trip', () {
    test('values come back as they went in, stored as their JSON', () async {
      await db.into(db.documents).insert(full);

      final row = await read('full');
      expect(row.meta, {
        'title': 'a',
        'nested': {
          'n': [1, null],
        },
      });
      expect(row.blocks, [
        {'type': 'p'},
        <String, Object?>{},
      ]);
      expect(row.counts, [1, 2, 3]);
      expect(row.tags, ['x', 'y']);
      expect(row.metaOrNull, {'k': true});
      expect(row.blocksOrNull, [
        {'a': 1},
      ]);
      expect(row.countsOrNull, [0]);
      expect(row.tagsOrNull, ['z']);

      expect(await stored('full'), {
        'id': 'full',
        'meta': '{"title":"a","nested":{"n":[1,null]}}',
        'blocks': '[{"type":"p"},{}]',
        'counts': '[1,2,3]',
        'tags': '["x","y"]',
        'meta_or_null': '{"k":true}',
        'blocks_or_null': '[{"a":1}]',
        'counts_or_null': '[0]',
        'tags_or_null': '["z"]',
      });
    });

    test('null is stored as NULL, and an empty value is not null '
        '(K2-37)', () async {
      await db
          .into(db.documents)
          .insert(
            DocumentsCompanion.insert(
              id: 'nulls',
              metaOrNull: const Value(null),
              blocksOrNull: const Value(null),
              countsOrNull: const Value(null),
              tagsOrNull: const Value(null),
            ),
          );
      await db
          .into(db.documents)
          .insert(
            DocumentsCompanion.insert(
              id: 'empties',
              metaOrNull: const Value({}),
              blocksOrNull: const Value([]),
              countsOrNull: const Value([]),
              tagsOrNull: const Value([]),
            ),
          );

      final nulls = await stored('nulls');
      final empties = await stored('empties');
      for (final column in [
        'meta_or_null',
        'blocks_or_null',
        'counts_or_null',
        'tags_or_null',
      ]) {
        expect(nulls[column], isNull, reason: column);
      }
      expect(empties['meta_or_null'], '{}');
      expect(empties['blocks_or_null'], '[]');
      expect(empties['counts_or_null'], '[]');
      expect(empties['tags_or_null'], '[]');

      final nullRow = await read('nulls');
      expect(nullRow.metaOrNull, isNull);
      expect(nullRow.blocksOrNull, isNull);
      expect(nullRow.countsOrNull, isNull);
      expect(nullRow.tagsOrNull, isNull);
      final emptyRow = await read('empties');
      expect(emptyRow.metaOrNull, allOf(isNotNull, isEmpty));
      expect(emptyRow.blocksOrNull, allOf(isNotNull, isEmpty));
      expect(emptyRow.countsOrNull, allOf(isNotNull, isEmpty));
      expect(emptyRow.tagsOrNull, allOf(isNotNull, isEmpty));

      // K2-37: with null written as '{}', no row was ever IS NULL.
      final isNullRows = await (db.select(
        db.documents,
      )..where((d) => d.metaOrNull.isNull())).get();
      expect(isNullRows.map((d) => d.id), ['nulls']);
    });

    test('NOT NULL columns take their defaults', () async {
      await db
          .into(db.documents)
          .insert(DocumentsCompanion.insert(id: 'defaults'));

      final row = await read('defaults');
      expect(row.meta, isEmpty);
      expect(row.blocks, isEmpty);
      expect(row.counts, isEmpty);
      expect(row.tags, isEmpty);
      expect(row.metaOrNull, isNull);
      expect(row.blocksOrNull, isNull);
      expect(row.countsOrNull, isNull);
      // A nullable column with a default, as the apps declare some.
      expect(row.tagsOrNull, allOf(isNotNull, isEmpty));
    });

    test('lists read back are unmodifiable (K2-40)', () async {
      await db.into(db.documents).insert(full);

      final row = await read('full');
      expect(() => row.tags.add('z'), throwsUnsupportedError);
      expect(() => row.counts.add(4), throwsUnsupportedError);
      expect(() => row.blocks.add({}), throwsUnsupportedError);
      expect(() => row.tagsOrNull!.add('z'), throwsUnsupportedError);
    });

    test('a corrupt stored value fails the read instead of being '
        'repaired', () async {
      for (final (column, text, converter, mentions) in const [
        ('meta', '[1]', 'JsonConverter', ['expected a JSON object']),
        ('blocks', '[{"a":1},2]', 'JsonListConverter', ['element 1', 'int']),
        ('counts', '[1,null]', 'IntListConverter', ['element 1', 'Null']),
        ('tags', '["a",1]', 'StringListConverter', ['element 1', 'int']),
        // Text, not NULL: the nullable wrapper hands it to the converter.
        ('meta_or_null', 'null', 'JsonConverter', ['Null']),
        ('tags_or_null', '"a"', 'StringListConverter', ['String']),
      ]) {
        await db.customStatement(
          'INSERT INTO documents (id, $column) VALUES (?, ?)',
          [column, text],
        );
        await expectLater(
          read(column),
          throwsA(isRejection(converter, mentions: mentions)),
          reason: '$column = $text',
        );
      }
    });
  });

  group('data class JSON, the sync path', () {
    test('toJson hands out the values the row holds, not their JSON '
        'text', () async {
      await db.into(db.documents).insert(full);
      await db
          .into(db.documents)
          .insert(DocumentsCompanion.insert(id: 'defaults'));

      final row = await read('full');
      final json = row.toJson();
      expect(json['meta'], same(row.meta));
      expect(json['blocks'], same(row.blocks));
      expect(json['counts'], same(row.counts));
      expect(json['tags'], same(row.tags));
      expect(json['metaOrNull'], same(row.metaOrNull));
      // On the wire: nested JSON, not a string holding JSON.
      expect(
        jsonEncode(json),
        allOf(
          contains('"meta":{"title":"a","nested":{"n":[1,null]}}'),
          contains('"tags":["x","y"]'),
        ),
      );

      final defaults = (await read('defaults')).toJson();
      expect(defaults['meta'], <String, Object?>{});
      expect(defaults['metaOrNull'], isNull);
      expect(defaults['countsOrNull'], isNull);
    });

    test('fromJson goes through the converters', () {
      final row = Document.fromJson(
        pulled('p', {
          'counts': [1, 2.0, 3e2],
        }),
      );

      // Only IntListConverter turns a whole double into an int ...
      expect(row.counts, [1, 2, 300]);
      expect(row.counts, everyElement(isA<int>()));
      // ... and only the converters hand out unmodifiable lists.
      expect(() => row.counts.add(4), throwsUnsupportedError);
      expect(() => row.tags.add('z'), throwsUnsupportedError);
      expect(() => row.blocksOrNull!.add({}), throwsUnsupportedError);
      expect(row.meta, {
        'title': 'a',
        'nested': {
          'n': [1, null],
        },
      });
      expect(row.metaOrNull, isNull);
      expect(row.countsOrNull, isNull);
      expect(row.tagsOrNull, allOf(isNotNull, isEmpty));
    });

    test('a row survives the wire both ways, null included', () async {
      await db.into(db.documents).insert(full);
      await db
          .into(db.documents)
          .insert(
            DocumentsCompanion.insert(
              id: 'nulls',
              metaOrNull: const Value(null),
              tagsOrNull: const Value(null),
            ),
          );

      for (final id in ['full', 'nulls']) {
        final before = await stored(id);
        final row = await read(id);
        final back = Document.fromJson(
          jsonDecode(jsonEncode(row.toJson())) as Map<String, Object?>,
        );
        expectSameRow(back, row);

        // Written back, the stored text is what it was: no null became {}.
        await db.into(db.documents).insertOnConflictUpdate(back);
        expect(await stored(id), before, reason: id);
      }
    });

    test('a corrupt element makes fromJson throw, whatever the column', () {
      for (final (column, value, converter, mentions) in const [
        ('meta', <Object?>[1], 'JsonConverter', ['expected a JSON object']),
        (
          'blocks',
          <Object?>[
            {'a': 1},
            2,
          ],
          'JsonListConverter',
          ['element 1', 'int'],
        ),
        ('counts', <Object?>[1, null], 'IntListConverter', ['element 1']),
        ('counts', <Object?>[1.5], 'IntListConverter', ['element 0']),
        ('tags', <Object?>['a', 1], 'StringListConverter', ['element 1']),
        ('tags', 'a', 'StringListConverter', ['expected a JSON array']),
        ('metaOrNull', 'x', 'JsonConverter', ['String']),
        ('blocksOrNull', <Object?>[3], 'JsonListConverter', ['element 0']),
        ('countsOrNull', <Object?>['1'], 'IntListConverter', ['element 0']),
        ('tagsOrNull', <Object?>[null], 'StringListConverter', ['element 0']),
      ]) {
        expect(
          () => Document.fromJson(pulled('p', {column: value})),
          throwsA(isRejection(converter, mentions: mentions)),
          reason: '$column: $value',
        );
      }
    });

    test('null makes fromJson throw for a NOT NULL column, and is null for a '
        'nullable one', () {
      for (final (column, converter) in const [
        ('meta', 'JsonConverter'),
        ('blocks', 'JsonListConverter'),
        ('counts', 'IntListConverter'),
        ('tags', 'StringListConverter'),
      ]) {
        expect(
          () => Document.fromJson(pulled('p', {column: null})),
          throwsA(isRejection(converter, mentions: ['Null'])),
          reason: column,
        );
      }
      final row = Document.fromJson(
        pulled('p', {
          'metaOrNull': null,
          'blocksOrNull': null,
          'countsOrNull': null,
          'tagsOrNull': null,
        }),
      );
      expect([
        row.metaOrNull,
        row.blocksOrNull,
        row.countsOrNull,
        row.tagsOrNull,
      ], everyElement(isNull));
    });

    test('one bad pulled row fails alone, without its content in the error: '
        'what skipInvalidPulledRows relies on', () async {
      final page = [
        pulled('a'),
        pulled('b', {
          'tags': ['x', 'secret-abc123', 7],
        }),
        pulled('c'),
      ];

      // The shape of the pull loop: fromJson per row inside a try, the rows
      // it could read stored, the others reported.
      final rows = <Document>[];
      final skipped = <Object>[];
      for (final json in page) {
        try {
          rows.add(Document.fromJson(json));
        } on Object catch (e) {
          skipped.add(e);
        }
      }
      await db.batch((b) => b.insertAllOnConflictUpdate(db.documents, rows));

      expect(
        (await db.select(db.documents).get()).map((d) => d.id),
        unorderedEquals(['a', 'c']),
      );
      expect(
        skipped.single,
        isRejection(
          'StringListConverter',
          mentions: ['element 2', 'int'],
          never: ['secret-abc123'],
        ),
      );
    });
  });

  // Not this package: what docs/database-tables.md and the README offer
  // instead of it, checked against the drift they document.
  group('the TypeConverter.json2 recipes in the docs', () {
    Future<Recipe> readRecipe(String id) =>
        (db.select(db.recipes)..where((r) => r.id.equals(id))).getSingle();

    test('build, and keep null and values apart', () async {
      await db
          .into(db.recipes)
          .insert(
            RecipesCompanion.insert(
              id: 'r',
              settings: {'a': 1},
              counts: [1, 2],
              tags: const Value(null),
              preferences: const Value(Preferences(theme: 'dark')),
            ),
          );

      final row = await readRecipe('r');
      expect(row.settings, {'a': 1});
      expect(row.counts, [1, 2]);
      expect(row.blocks, isNull);
      expect(row.tags, isNull);
      expect(row.preferences?.theme, 'dark');
      expect(
        (await db.customSelect('SELECT tags FROM recipes').getSingle()).data,
        {'tags': null},
      );

      // The model itself goes into the JSON, not a string of it.
      final json = row.toJson();
      expect(json['preferences'], {'theme': 'dark'});
      final back = Recipe.fromJson(
        jsonDecode(jsonEncode(json)) as Map<String, Object?>,
      );
      expect(back.preferences?.theme, 'dark');
      expect(back.tags, isNull);
    });

    test('throw on bad data, without naming what was wrong', () async {
      // A wrong element is a TypeError from the cast.
      expect(
        () => Recipe.fromJson({
          'id': 'r',
          'settings': <String, Object?>{},
          'counts': [1, 'x'],
        }),
        throwsA(isA<TypeError>()),
      );
      // Text that is not JSON is jsonDecode's FormatException, which quotes
      // the text.
      await db.customStatement(
        'INSERT INTO recipes (id, settings, counts) VALUES (?, ?, ?)',
        ['bad', '{"token":"secret-abc123"', '[]'],
      );
      await expectLater(
        readRecipe('bad'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.toString(),
            'toString()',
            contains('secret-abc123'),
          ),
        ),
      );
    });
  });
}
