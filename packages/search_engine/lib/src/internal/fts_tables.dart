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
  /// nothing measurable.
  ///
  /// A table that is there already is not written to at all: the setting is
  /// persistent, and it may be another user's table — `reconcile` makes
  /// sure every user's table exists at every start. Setting it again reads
  /// the table's structure, so one damaged table of anybody's made every
  /// `start()` and `clear()` of everybody fail with `fts5: corruption found`
  /// (QA N1).
  Future<void> create(String table) async {
    if (await exists(table)) return;
    await _db.customStatement(sqlFor(table));
    await _db.customStatement(
      "INSERT INTO $table($table, rank) VALUES('automerge', 8)",
    );
  }

  /// Whether a table named [table] exists.
  Future<bool> exists(String table) async =>
      (await _db
              .customSelect(
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
                variables: [Variable.withString(table)],
              )
              .get())
          .isNotEmpty;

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

  /// `DROP TABLE`, with a way out for a table that refuses to be dropped:
  /// its rows deleted instead, so that what it held is gone all the same.
  /// When that fails too, the error of the drop is thrown.
  ///
  /// (Signal's way out, `'delete-all'`, is for contentless tables: on a
  /// table like these, which keep their text, FTS5 refuses it with a "SQL
  /// logic error" — which is all that ever came out of it.)
  Future<void> drop(String table) async {
    try {
      await _db.customStatement('DROP TABLE IF EXISTS $table');
    } catch (error, stackTrace) {
      try {
        await _db.customStatement('DELETE FROM $table');
      } catch (_) {
        Error.throwWithStackTrace(error, stackTrace);
      }
    }
  }

  /// Drops every table of this package that no registered kind expects.
  ///
  /// Best effort, table by table: a table nobody reads any more that cannot
  /// be dropped — a damaged one, say — is left for the next start, and does
  /// not stop this one.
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
      try {
        await drop(name);
      } catch (_) {
        // Not read by any search: nothing is lost by trying again later.
      }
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

  /// Merges everything of [tables] into one b-tree. Fast searches
  /// afterwards, but it blocks writes while it runs — for an app that knows
  /// the device is idle.
  ///
  /// A table SQLite finds damaged is passed over: optimizing it cannot work,
  /// and it must not keep the others as they are. It is its user's search
  /// that finds it and has it built again. Returns the tables passed over.
  Future<List<String>> optimize(Iterable<String> tables) async {
    final damaged = <String>[];
    for (final table in tables) {
      try {
        await _db.customStatement(
          "INSERT INTO $table($table, rank) VALUES('optimize', 0)",
        );
      } catch (error) {
        if (!isDamage(error)) rethrow;
        damaged.add(table);
      }
    }
    return damaged;
  }

  /// Whether [error] is SQLite saying that what it read is damaged — the
  /// `SQLITE_CORRUPT` family, FTS5's `corruption found reading blob`
  /// included.
  ///
  /// Told by SQLite's own words for it, which every build uses and which
  /// survive whatever carried the error here: through an isolate or a web
  /// worker it comes as the remote error's text, and this package does not
  /// depend on `sqlite3` to name its exception type.
  static bool isDamage(Object error) =>
      '$error'.contains('database disk image is malformed');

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
