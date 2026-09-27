import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

/// The tables of the FTS5 index: making them, dropping them, and keeping
/// them in shape.
///
/// Everything here is `customStatement`, because drift cannot express the
/// commands FTS5 takes through inserts into a table's own name.
@internal
final class FtsTables {
  const FtsTables(this._db);

  final GeneratedDatabase _db;

  /// Creates [table] if a table of that name is not there already.
  Future<void> create(String table) => _db.customStatement(sqlFor(table));

  /// The `CREATE VIRTUAL TABLE` of one document table.
  ///
  /// `trigram remove_diacritics 1` is what makes `sehir` find `şehir`
  /// without a shadow column beside every text column — and what makes the
  /// highlight give back the glyphs that were written.
  static String sqlFor(String table) =>
      'CREATE VIRTUAL TABLE IF NOT EXISTS $table USING fts5('
      'original_id UNINDEXED, user_id UNINDEXED, title, description, content, '
      "tokenize = 'trigram remove_diacritics 1')";

  /// `DROP TABLE`, with the way out Signal had to ship: a corrupt FTS5 table
  /// can refuse to be dropped, and an index nobody can delete must not stop
  /// an app from indexing.
  Future<void> drop(String table) async {
    try {
      await _db.customStatement('DROP TABLE IF EXISTS $table');
    } catch (_) {
      await _db.customStatement(
        "INSERT INTO $table($table) VALUES('delete-all')",
      );
    }
  }

  /// Drops every table of this package that no registered kind expects.
  Future<void> dropUnexpected(Set<String> expected) async {
    final rows = await _db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'table' "
          r"AND name LIKE 'global\_search\_\_%' ESCAPE '\'",
        )
        .get();
    for (final row in rows) {
      final name = row.read<String>('name');
      // Shadow tables (`…_data`, `…_idx`) do not match and are dropped with
      // the table they belong to.
      if (!_tablePattern.hasMatch(name) || expected.contains(name)) continue;
      await drop(name);
    }
  }

  /// Runs bounded merge steps on [kinds] — never the blocking `optimize`,
  /// which can take minutes on a big index and holds the write lock while it
  /// does. [steps] small merges leave the index measurably tidier and give
  /// the event loop a turn in between.
  Future<void> merge(Iterable<String> tables, {int steps = 4}) async {
    for (final table in tables) {
      for (var step = 0; step < steps; step++) {
        await _db.customStatement(
          "INSERT INTO $table($table, rank) VALUES('merge', 16)",
        );
        await Future<void>.delayed(Duration.zero);
      }
    }
  }

  /// Merges everything of [kinds] into one b-tree. Fast searches afterwards,
  /// but it blocks writes while it runs — for an app that knows the device
  /// is idle.
  Future<void> optimize(Iterable<String> tables) async {
    for (final table in tables) {
      await _db.customStatement(
        "INSERT INTO $table($table, rank) VALUES('optimize', 0)",
      );
    }
  }

  /// Asks SQLite whether [tables] are still sound, and returns the kinds
  /// of those that are not.
  Future<Set<String>> verify(
    Iterable<({String kind, String table})> tables,
  ) async {
    final broken = <String>{};
    for (final (:kind, :table) in tables) {
      try {
        await _db.customStatement(
          "INSERT INTO $table($table, rank) VALUES('integrity-check', 0)",
        );
      } catch (_) {
        // The check reports corruption by failing; nothing it says adds to
        // "this table has to be written again".
        broken.add(kind);
      }
    }
    return broken;
  }

  /// A document table of this package — of this release or of the one
  /// before it, which had no user in the name — as opposed to the shadow
  /// tables FTS5 keeps beside one (`…_data`, `…_idx`), which go with it when
  /// it is dropped.
  static final RegExp _tablePattern = RegExp(
    r'^global_search__[A-Za-z0-9_]+__g\d+$',
  );
}
