import 'dart:async';
import 'dart:math';

import 'package:docs_example/database/database.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show immutable;

/// Words the generated text is built from — English and Turkish mixed, so a
/// query typed without diacritics has something to fail on if the normalizer
/// ever stops working.
const _words = [
  'harbour',
  'lantern',
  'meadow',
  'compass',
  'ledger',
  'thicket',
  'anchor',
  'mirror',
  'granite',
  'willow',
  'signal',
  'ember',
  'archive',
  'cobalt',
  'pasture',
  'kettle',
  'marble',
  'timber',
  'velvet',
  'ripple',
  'şehir',
  'çağrı',
  'ığdır',
  'öğrenci',
  'güneş',
  'ışık',
  'çalışma',
  'düğün',
  'gözlük',
  'yağmur',
  'köprü',
  'sürücü',
  'bahçe',
  'kılıç',
  'ödül',
  'şeker',
  'dünya',
  'çiçek',
  'ağaç',
  'özgür',
];

/// Who writes the quotes and the messages. Half of them need folding too.
const _people = [
  'Ayşe Yılmaz',
  'Çağrı Demir',
  'Öykü Şahin',
  'Ian Doyle',
  'Mara Fenn',
  'Tomas Ek',
  'Işıl Kaya',
  'Ugo Renzi',
];

/// The channels messages are written in — `SearchText.scope` of that kind.
///
/// Stored as names, without a `#`: the `#` is how the search screen shows a
/// channel and how a reader types one, not part of it.
const labChannels = ['duyurular', 'destek', 'random', 'genel'];

/// A word that occurs nowhere else, so its hit count is known in advance.
const markerWord = 'zanzibar';

/// One item in every [markerEvery] carries [markerWord].
const markerEvery = 250;

/// The three kinds the lab generates.
const labKinds = ['articles', 'quotes', 'messages'];

/// How many items the lab offers to generate at once.
const labBulkSizes = [1000, 10000, 100000];

/// How the generated items are split, repeated from the first one on.
///
/// Weighted towards the short kinds on purpose: a hundred thousand items has
/// to fit in a browser, and an article costs its sections on top of itself.
/// The pattern is nine long and [markerEvery] is 250, which share no factor,
/// so the marked items still land on every kind in turn.
const _kindPattern = [
  'articles',
  'quotes',
  'messages',
  'quotes',
  'messages',
  'quotes',
  'messages',
  'quotes',
  'messages',
];

/// What [labBulkSizes] writes, in words, for the screens that offer it.
const labMixDescription =
    'about 1 article in 9 (with 1–2 sections of its own), the rest short '
    'quotes and messages';

/// The text of an article, assembled from its sections — the `content`
/// callback of the `articles` kind.
///
/// This is the shape most apps have: the text a user searches for is in child
/// rows, not in the row that owns it. `SearchDependency` is what makes
/// editing one section re-index the article it belongs to.
Future<String> articleText(AppDatabase db, Article article) async {
  final sections =
      await (db.select(db.articleSections)
            ..where((section) => section.articleId.equals(article.id))
            ..orderBy([(section) => OrderingTerm(expression: section.ordinal)]))
          .get();
  return [for (final section in sections) '${section.heading} ${section.body}']
      .join('\n');
}

/// One generated row, as the sheet behind a search hit shows it.
@immutable
final class const LabItem({
  required final String title,
  required final String body,

  /// The channel of a message; null for the other kinds.
  final String? scope,
});

/// What one bulk run did.
@immutable
final class const LabInsertReport({
  /// Items written — articles + quotes + messages. Less than the run asked
  /// for when it was [cancelled].
  required final int items,

  /// Rows actually written, sections included.
  required final int rows,

  /// How long the inserts took, indexing excluded.
  required final Duration elapsed,

  /// How many of the new items carry [markerWord].
  required final int markers,

  /// Whether the run was stopped before it had written everything.
  final bool cancelled = false,
}) {
  /// Rows per second, `0` when the run was too short to measure.
  double get rowsPerSecond =>
      elapsed.inMicroseconds == 0 ? 0 : rows * 1e6 / elapsed.inMicroseconds;
}

/// Generates and removes the Search lab's rows.
///
/// Everything here is a pure function of `(seed, offset, count)`: the same
/// three numbers always produce the same rows, so a scenario can state
/// exactly how many hits a word must have. The offset is the number of items
/// already in the database, which is what keeps two runs in a row from
/// writing the same ids twice.
///
/// Nothing in this class knows about the search index. The rows are written
/// with plain drift; the engine's triggers do the rest.
final class SearchLabData {
  const new(this._db);

  /// Items per transaction. Large enough that twenty thousand rows do not
  /// cost twenty thousand commits, small enough that the UI gets a frame in
  /// between.
  static const batchSize = 500;

  final AppDatabase _db;

  /// How many items with [markerWord] a run of [count] items starting at
  /// [from] produces.
  static int markersIn({required int from, required int count}) {
    var markers = 0;
    for (var index = from; index < from + count; index++) {
      if (_isMarker(index)) markers++;
    }
    return markers;
  }

  /// Writes [count] items, cycling through [_kindPattern], and reports what
  /// it wrote.
  ///
  /// One batch is built, written and thrown away before the next one starts,
  /// so a hundred thousand items never exist at once — which is what makes
  /// the big size survivable in a browser, where the database is a WebAssembly
  /// build of SQLite and the whole thing runs next to the UI.
  ///
  /// [onProgress] is called after every batch with the number of items
  /// written so far. Between batches the generator hands the frame back, so
  /// the progress actually moves, the app stays usable, and [isCancelled] —
  /// which the UI's Stop button sets — is asked before the next batch.
  Future<LabInsertReport> generate({
    required int count,
    int seed = 1,
    void Function(int items)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final from = await countItems();
    final random = Random(seed + from);
    final watch = Stopwatch()..start();
    var rows = 0;
    var written = 0;

    while (written < count && !(isCancelled?.call() ?? false)) {
      final size = min(batchSize, count - written);
      rows += await _writeBatch(random, from: from + written, count: size);
      written += size;
      onProgress?.call(written);
      // Hand the frame back: without this the whole run is one jank.
      await Future<void>.delayed(Duration.zero);
    }

    return LabInsertReport(
      items: written,
      rows: rows,
      elapsed: watch.elapsed,
      markers: markersIn(from: from, count: written),
      cancelled: written < count,
    );
  }

  /// Removes every generated row. The engine's DELETE triggers turn that into
  /// one queue row per document, which is the point of doing it at scale.
  Future<Duration> wipe() async {
    final watch = Stopwatch()..start();
    await _db.transaction(() async {
      await _db.delete(_db.articleSections).go();
      await _db.delete(_db.articles).go();
      await _db.delete(_db.quotes).go();
      await _db.delete(_db.messages).go();
    });
    return watch.elapsed;
  }

  /// How many items exist, per kind.
  Future<Map<String, int>> countsByKind() async => {
    'articles': await _countOf(_db.articles),
    'quotes': await _countOf(_db.quotes),
    'messages': await _countOf(_db.messages),
  };

  /// How many items exist in total — the offset of the next run.
  Future<int> countItems() async =>
      (await countsByKind()).values.fold<int>(0, (sum, count) => sum + count);

  /// Writes one item of each of the three kinds by hand, from [title] and
  /// [body], and returns the id of the new row.
  ///
  /// Used by the lab's "add one item" card, which then measures how long it
  /// takes for that row to turn up in a search.
  Future<String> addOne({
    required String kind,
    required String title,
    required String body,
    String channel = 'genel',
    DateTime? now,
  }) async {
    final id = 'lab-hand-${DateTime.now().microsecondsSinceEpoch}';
    final at = now ?? DateTime.now().toUtc();
    switch (kind) {
      case 'articles':
        await _db
            .into(_db.articles)
            .insert(
              ArticlesCompanion.insert(
                id: id,
                title: title,
                summary: Value(body),
                updatedAt: at,
              ),
            );
      case 'quotes':
        await _db
            .into(_db.quotes)
            .insert(
              QuotesCompanion.insert(
                id: id,
                author: title,
                body: body,
                updatedAt: at,
              ),
            );
      case 'messages':
        await _db
            .into(_db.messages)
            .insert(
              MessagesCompanion.insert(
                id: id,
                sender: title,
                body: body,
                channel: channel,
                updatedAt: at,
              ),
            );
      default:
        throw ArgumentError.value(
          kind,
          'kind',
          'the Search lab writes ${labKinds.join(', ')}',
        );
    }
    return id;
  }

  /// The row behind a search hit of one of the lab's kinds, or null when it
  /// is gone.
  ///
  /// An article is shown with the text of its sections, because that is what
  /// the hit usually matched on.
  Future<LabItem?> item({required String kind, required String id}) async {
    switch (kind) {
      case 'articles':
        final article = await (_db.select(
          _db.articles,
        )..where((row) => row.id.equals(id))).getSingleOrNull();
        if (article == null) return null;
        return LabItem(
          title: article.title,
          body: [
            ?article.summary,
            await articleText(_db, article),
          ].join('\n\n'),
        );
      case 'quotes':
        final quote = await (_db.select(
          _db.quotes,
        )..where((row) => row.id.equals(id))).getSingleOrNull();
        return quote == null
            ? null
            : LabItem(title: quote.author, body: quote.body);
      case 'messages':
        final message = await (_db.select(
          _db.messages,
        )..where((row) => row.id.equals(id))).getSingleOrNull();
        return message == null
            ? null
            : LabItem(
                title: message.sender,
                body: message.body,
                scope: message.channel,
              );
      default:
        return null;
    }
  }

  /// One transaction: the items of one batch and the sections of their
  /// articles.
  Future<int> _writeBatch(
    Random random, {
    required int from,
    required int count,
  }) async {
    final articles = <ArticlesCompanion>[];
    final sections = <ArticleSectionsCompanion>[];
    final quotes = <QuotesCompanion>[];
    final messages = <MessagesCompanion>[];

    for (var index = from; index < from + count; index++) {
      final marker = _isMarker(index);
      final at = _updatedAt(index);
      switch (_kindPattern[index % _kindPattern.length]) {
        case 'articles':
          final id = 'lab-article-$index';
          articles.add(
            ArticlesCompanion.insert(
              id: id,
              title: _phrase(random, 4, capitalized: true),
              summary: Value(_phrase(random, 14, marker: marker)),
              updatedAt: at,
            ),
          );
          // One or two sections: the text an article is really searched by
          // lives here, behind the `content` callback.
          for (var ordinal = 0; ordinal < 1 + random.nextInt(2); ordinal++) {
            sections.add(
              ArticleSectionsCompanion.insert(
                id: '$id-s$ordinal',
                articleId: id,
                heading: _phrase(random, 3, capitalized: true),
                body: _phrase(random, 30),
                ordinal: ordinal,
              ),
            );
          }
        case 'quotes':
          quotes.add(
            QuotesCompanion.insert(
              id: 'lab-quote-$index',
              author: _people[random.nextInt(_people.length)],
              body: _phrase(random, 16, marker: marker),
              updatedAt: at,
            ),
          );
        case 'messages':
          messages.add(
            MessagesCompanion.insert(
              id: 'lab-message-$index',
              sender: _people[random.nextInt(_people.length)],
              body: _phrase(random, 12, marker: marker),
              channel: labChannels[index % labChannels.length],
              updatedAt: at,
            ),
          );
      }
    }

    await _db.batch((batch) {
      batch
        ..insertAll(_db.articles, articles, mode: InsertMode.insertOrReplace)
        ..insertAll(
          _db.articleSections,
          sections,
          mode: InsertMode.insertOrReplace,
        )
        ..insertAll(_db.quotes, quotes, mode: InsertMode.insertOrReplace)
        ..insertAll(_db.messages, messages, mode: InsertMode.insertOrReplace);
    });

    return articles.length + sections.length + quotes.length + messages.length;
  }

  Future<int> _countOf(TableInfo<Table, Object?> table) async {
    final count = countAll();
    final row = await (_db.selectOnly(table)..addColumns([count])).getSingle();
    return row.read(count)!;
  }

  /// A run of [words] words, with [markerWord] dropped in the middle when
  /// [marker] is set.
  static String _phrase(
    Random random,
    int words, {
    bool capitalized = false,
    bool marker = false,
  }) {
    final picked = [
      for (var i = 0; i < words; i++) _words[random.nextInt(_words.length)],
    ];
    if (marker) picked.insert(words ~/ 2, markerWord);
    if (!capitalized) return picked.join(' ');
    return [
      for (final word in picked)
        word.isEmpty ? word : word[0].toUpperCase() + word.substring(1),
    ].join(' ');
  }

  static bool _isMarker(int index) => (index + 1) % markerEvery == 0;

  /// Deterministic timestamps, one minute apart, so "newest first" has
  /// something to order by and two runs of the same seed agree.
  static DateTime _updatedAt(int index) =>
      DateTime.utc(2026).add(Duration(minutes: index));
}
