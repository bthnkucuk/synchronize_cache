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

  /// Creates [table] if a table of that name is not there already, and sets
  /// how eagerly it merges: `automerge` 8 instead of FTS5's 4, so a pass
  /// spends less of its writes merging segments that [tidy] merges after
  /// the pass anyway. A first index of 100,000 documents wrote a quarter
  /// faster for it, and the handful more segments in between cost a query
  /// nothing measurable. The setting is persistent, so setting it again on
  /// a table that exists is harmless.
  Future<void> create(String table) async {
    await _db.customStatement(sqlFor(table));
    await _db.customStatement(
      "INSERT INTO $table($table, rank) VALUES('automerge', 8)",
    );
  }

  /// The `CREATE VIRTUAL TABLE` of one document table: the text, and
  /// nothing else. Where a document came from is in `search_lookup`, whose
  /// `id` is the document's rowid here.
  ///
  /// `trigram remove_diacritics 1` is what makes `sehir` find `şehir`
  /// without a shadow column beside every text column — and what makes the
  /// highlight give back the glyphs that were written.
  static String sqlFor(String table) =>
      'CREATE VIRTUAL TABLE IF NOT EXISTS $table USING fts5('
      'title, description, content, '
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

  /// How many segments [table] is made of — one row per segment and page
  /// in FTS5's `_idx` shadow table, so this is a small read.
  ///
  /// A freshly loaded table has a handful; every one of them costs a query
  /// one more b-tree lookup per term, and a table that was written without
  /// merging in between can end up with hundreds.
  Future<int> segmentsOf(String table) async {
    final row = await _db
        .customSelect('SELECT COUNT(DISTINCT segid) AS n FROM ${table}_idx')
        .getSingle();
    return row.read<int>('n');
  }

  /// Merges [table] in bounded steps until a step changes nothing, at most
  /// [maxSteps] of them, with the event loop given a turn in between — never
  /// the blocking `optimize`, which holds the write lock for as long as it
  /// takes. A negative `merge` argument tells FTS5 to merge whatever there is
  /// to merge (a positive one waits for `usermerge` segments on one level,
  /// which with the default `automerge` never come); `total_changes()` says
  /// whether a step did anything.
  Future<void> tidy(String table, {int maxSteps = 64}) async {
    var before = await _totalChanges();
    for (var step = 0; step < maxSteps; step++) {
      await _db.customStatement(
        "INSERT INTO $table($table, rank) VALUES('merge', -500)",
      );
      final after = await _totalChanges();
      if (after == before) return;
      before = after;
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<int> _totalChanges() async {
    final row = await _db
        .customSelect('SELECT total_changes() AS n')
        .getSingle();
    return row.read<int>('n');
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
