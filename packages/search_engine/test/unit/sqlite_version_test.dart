// The SQLite every test of this package runs on: which one it is, and
// whether it has what the package is built on. When this file fails, the
// rest of the suite fails in ways that do not say why.
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:test/test.dart';

/// Opens a database without a schema: what is asked here is a question about
/// the SQLite library, not about this package's tables.
final class _NoSchema implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

/// `X.Y.Z` as SQLite counts it (`SQLITE_VERSION_NUMBER`): X*1000000 +
/// Y*1000 + Z, so two versions compare as numbers.
int versionNumber(String version) {
  final [major, minor, patch] = version.split('.').map(int.parse).toList();
  return major * 1000000 + minor * 1000 + patch;
}

void main() {
  late QueryExecutor sqlite;

  setUp(() async {
    sqlite = NativeDatabase.memory();
    addTearDown(sqlite.close);
    await sqlite.ensureOpen(_NoSchema());
  });

  test('is SQLite 3.45.0 or newer', () async {
    final rows = await sqlite.runSelect(
      'SELECT sqlite_version() AS version',
      const [],
    );
    final version = rows.single['version']! as String;

    // The point of this test: every run says which SQLite its results were
    // measured on.
    // ignore: avoid_print
    print('SQLite $version');
    expect(
      versionNumber(version),
      greaterThanOrEqualTo(versionNumber('3.45.0')),
      reason:
          'SQLite $version is too old for this package: every index table is '
          "created with the trigram tokenizer's `remove_diacritics` option, "
          'which exists since SQLite 3.45.0. Raise the `sqlite3` package — '
          'the SQLite drift loads comes with it — to a release that bundles '
          '3.45.0 or newer.',
    );
  });

  test('has FTS5 compiled in', () async {
    final rows = await sqlite.runSelect('PRAGMA compile_options', const []);

    expect(
      [for (final row in rows) row['compile_options']],
      contains('ENABLE_FTS5'),
      reason: 'every index table of this package is an FTS5 table',
    );
  });

  test(
    "a trigram table that removes diacritics finds 'cag' for 'çağ'",
    () async {
      await expectLater(
        sqlite.runCustom(
          'CREATE VIRTUAL TABLE probe USING '
          "fts5(x, tokenize = 'trigram remove_diacritics 1')",
        ),
        completes,
        reason: 'what every index table of this package is created with',
      );
      await sqlite.runInsert('INSERT INTO probe (x) VALUES (?)', ['cag']);

      final found = await sqlite.runSelect(
        'SELECT x FROM probe WHERE probe MATCH ?',
        ['çağ'],
      );

      expect(
        [for (final row in found) row['x']],
        equals(['cag']),
        reason:
            'the fold every search relies on: a query with accents finds the '
            'text without them',
      );
    },
  );
}
