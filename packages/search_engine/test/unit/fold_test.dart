// The Dart fold against the tokenizer's own, code point by code point: a
// highlight is only right while the two agree.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:search_engine/src/internal/fold.dart';
import 'package:test/test.dart';

final class _NoSchema implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

void main() {
  test('folds like the trigram tokenizer with remove_diacritics 1, for '
      'every code point up to U+1FFF and the curly quotes', () async {
    final sqlite = NativeDatabase.memory();
    addTearDown(sqlite.close);
    await sqlite.ensureOpen(_NoSchema());
    await sqlite.runCustom(
      'CREATE VIRTUAL TABLE t USING '
      "fts5(x, tokenize = 'trigram remove_diacritics 1')",
    );
    // Every term of every row, with the row it came from.
    await sqlite.runCustom(
      "CREATE VIRTUAL TABLE v USING fts5vocab('t', 'instance')",
    );
    await sqlite.runCustom('BEGIN');
    for (final unit in [
      for (var unit = 0x20; unit < 0x2000; unit++) unit,
      // ‘ ’ “ ”: kept as they are — by the tokenizer, and so by fold() —
      // which is why a query carries an apostrophe's other spellings
      // itself instead of the index folding them.
      0x2018, 0x2019, 0x201C, 0x201D,
    ]) {
      if (unit >= 0xD800 && unit <= 0xDFFF) continue;
      // One trigram per row: the code point between two plain letters.
      await sqlite.runInsert('INSERT INTO t (rowid, x) VALUES (?, ?)', [
        unit,
        'a${String.fromCharCode(unit)}b',
      ]);
    }
    await sqlite.runCustom('COMMIT');
    final rows = await sqlite.runSelect(
      'SELECT doc, term FROM v ORDER BY doc, term',
      const [],
    );
    final termsByUnit = <int, List<String>>{};
    for (final row in rows) {
      termsByUnit
          .putIfAbsent(row['doc']! as int, () => [])
          .add(row['term']! as String);
    }

    final differences = <String>[];
    for (final MapEntry(key: unit, value: terms) in termsByUnit.entries) {
      // A code point the tokenizer folds to more than one, or drops, would
      // show up as more than one term or none — nothing in this range does.
      expect(terms, hasLength(1), reason: 'U+${unit.toRadixString(16)}');
      final term = terms.single;
      expect(term.length, equals(3), reason: 'U+${unit.toRadixString(16)}');
      final theirs = term.codeUnitAt(1);
      final ours = foldCodeUnit(unit);
      if (ours != theirs) {
        differences.add(
          'U+${unit.toRadixString(16)}: SQLite ${theirs.toRadixString(16)}, '
          'fold() ${ours.toRadixString(16)}',
        );
      }
    }
    expect(
      differences,
      isEmpty,
      reason:
          'fold() must match the tokenizer; regenerate _folds in '
          'lib/src/internal/fold.dart from this test\'s SQLite',
    );
    expect(termsByUnit.length, greaterThan(7000));
    for (final unit in [0x2018, 0x2019, 0x201C, 0x201D]) {
      expect(
        termsByUnit[unit]!.single.codeUnitAt(1),
        equals(unit),
        reason: 'U+${unit.toRadixString(16)} is its own character',
      );
    }
  });

  test('keeps the length and the positions of the text', () {
    const text = 'Şehir Işığı: über-groß & Ærø';
    final folded = fold(text);

    expect(folded.length, equals(text.length));
    expect(folded, equals('sehir isıgı: uber-groß & ærø'));
  });
}
