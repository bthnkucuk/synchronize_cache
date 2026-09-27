import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/search/search_lab_data.dart';

import '../helpers/test_database.dart';

/// The generator has one job beyond producing text: being predictable. A
/// scenario that says "exactly eight hits" is only worth something if the
/// same seed always writes the same rows.
void main() {
  late AppDatabase db;
  late SearchLabData data;

  setUp(() {
    db = createTestDatabase();
    data = SearchLabData(db);
  });

  tearDown(() => db.close());

  test('the same seed writes the same rows into another database', () async {
    final other = createTestDatabase();
    addTearDown(other.close);

    await data.generate(count: 60, seed: 7);
    await SearchLabData(other).generate(count: 60, seed: 7);

    expect(
      await db.select(db.quotes).get(),
      await other.select(other.quotes).get(),
    );
    expect(
      await db.select(db.messages).get(),
      await other.select(other.messages).get(),
    );
    expect(
      await db.select(db.articleSections).get(),
      await other.select(other.articleSections).get(),
    );
  });

  test('another seed writes other text under the same ids', () async {
    final other = createTestDatabase();
    addTearDown(other.close);

    await data.generate(count: 60, seed: 7);
    await SearchLabData(other).generate(count: 60, seed: 8);

    final mine = await db.select(db.quotes).get();
    final theirs = await other.select(other.quotes).get();
    expect(mine.map((q) => q.id), theirs.map((q) => q.id));
    expect(mine.map((q) => q.body), isNot(theirs.map((q) => q.body)));
  });

  test('exactly every ${markerEvery}th item carries the marker', () async {
    final report = await data.generate(count: 2 * markerEvery);

    expect(report.markers, 2);
    expect(SearchLabData.markersIn(from: 0, count: 2 * markerEvery), 2);

    // Every id ends in the item's number, so the marked rows say which items
    // they are — the 250th and the 500th, counting from one.
    final withMarker = [
      for (final quote in await db.select(db.quotes).get())
        if (quote.body.contains(markerWord)) quote.id,
      for (final message in await db.select(db.messages).get())
        if (message.body.contains(markerWord)) message.id,
      for (final article in await db.select(db.articles).get())
        if (article.summary?.contains(markerWord) ?? false) article.id,
    ];
    expect(
      {for (final id in withMarker) int.parse(id.split('-').last)},
      {markerEvery - 1, 2 * markerEvery - 1},
    );
  });

  test('a second run continues where the first stopped', () async {
    await data.generate(count: 30);
    final second = await data.generate(count: 30);

    expect(await data.countItems(), 60);
    expect(second.markers, 0, reason: '60 items is less than $markerEvery');
    // No id was written twice: 60 items, 60 rows across the three kinds.
    final counts = await data.countsByKind();
    expect(counts.values.fold<int>(0, (sum, count) => sum + count), 60);
  });

  test('the mix leans on the short kinds', () async {
    // Nine items is one turn of the pattern: one article, four quotes, four
    // messages. A hundred thousand articles with sections would not fit in a
    // browser; a hundred thousand messages do.
    await data.generate(count: 27);

    expect(await data.countsByKind(), {
      'articles': 3,
      'quotes': 12,
      'messages': 12,
    });
  });

  test('an article keeps its text in sections, in order', () async {
    await data.generate(count: 27);

    // An article has one or two sections; this one has to have two for the
    // order to mean anything.
    final articles = await db.select(db.articles).get();
    final withTwo = [
      for (final article in articles)
        (
          article: article,
          sections:
              await (db.select(db.articleSections)
                    ..where((s) => s.articleId.equals(article.id))
                    ..orderBy([(s) => OrderingTerm(expression: s.ordinal)]))
                  .get(),
        ),
    ].firstWhere((entry) => entry.sections.length > 1);

    final text = await articleText(db, withTwo.article);
    final positions = [
      for (final section in withTwo.sections) text.indexOf(section.body),
    ];
    expect(positions, everyElement(isNonNegative));
    expect(
      positions,
      orderedEquals(List.of(positions)..sort()),
      reason: 'the sections must be assembled in their ordinal order',
    );
  });

  test('a run that is stopped writes whole batches and says so', () async {
    var batches = 0;

    final report = await data.generate(
      count: SearchLabData.batchSize * 4,
      onProgress: (_) => batches++,
      // Stop after the first batch: the Stop button is asked between them,
      // never in the middle of a transaction.
      isCancelled: () => batches >= 1,
    );

    expect(report.cancelled, isTrue);
    expect(report.items, SearchLabData.batchSize);
    expect(await data.countItems(), SearchLabData.batchSize);
  });

  test('wiping removes every generated row', () async {
    await data.generate(count: 30);

    await data.wipe();

    expect(await data.countItems(), 0);
    expect(await db.select(db.articleSections).get(), isEmpty);
  });

  group('adding one by hand', () {
    test('writes the kind it was told to', () async {
      final id = await data.addOne(
        kind: 'messages',
        title: 'Öykü',
        body: 'kısa bir not',
        channel: 'destek',
      );

      final message = await db.select(db.messages).getSingle();
      expect(message.id, id);
      expect(message.sender, 'Öykü');
      expect(message.channel, 'destek');
    });

    test('refuses a kind the lab does not write', () async {
      expect(
        () => data.addOne(kind: 'todos', title: 'x', body: 'y'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('the row it wrote is readable behind a hit', () async {
      final id = await data.addOne(
        kind: 'quotes',
        title: 'Ian Doyle',
        body: 'a short line',
      );

      final item = await data.item(kind: 'quotes', id: id);
      expect(item!.title, 'Ian Doyle');
      expect(item.body, 'a short line');
    });
  });
}
