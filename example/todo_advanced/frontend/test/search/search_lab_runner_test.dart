import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/search/app_search.dart';
import 'package:todo_advanced_frontend/search/search_lab_data.dart';
import 'package:todo_advanced_frontend/search/search_lab_runner.dart';

import '../helpers/search_harness.dart';
import '../helpers/test_database.dart';

/// The generator has one owner, which both the Search tab and the Search lab
/// drive. What it has to get right is the state around a run: what is going
/// on, how far it is, and what it did.
void main() {
  late AppDatabase db;
  late AppSearch search;
  late SearchLabRunner runner;

  setUp(() async {
    db = createTestDatabase();
    search = createTestSearch(db, debounce: const Duration(minutes: 5));
    runner = SearchLabRunner(data: SearchLabData(db), search: search);
    await search.start(userId: testUser);
  });

  tearDown(() async {
    runner.dispose();
    search.dispose();
    await db.close();
  });

  test('a run writes the rows, indexes them and reports both', () async {
    await runner.generate(30);

    expect(runner.isRunning, isFalse);
    expect(runner.totals, {'articles': 4, 'quotes': 13, 'messages': 13});
    expect(runner.report, contains('Wrote 30 items'));
    expect(runner.report, contains('documents/s'));
    expect(await hitIds(search, markerWord), isEmpty);

    final state = await search.watchIndexState().first;
    expect(state.documents, 30);
    expect(state.isUpToDate, isTrue);
  });

  test('progress is reported while the run is going on', () async {
    final seen = <double?>[];
    runner.addListener(() => seen.add(runner.progress));

    await runner.generate(SearchLabData.batchSize * 2);

    expect(seen.first, 0, reason: 'the run starts at nothing written');
    expect(seen, contains(0.5));
    expect(runner.progress, isNull, reason: 'nothing is running any more');
  });

  test('stop ends the run after the batch it is writing', () async {
    runner.addListener(() {
      if (runner.written >= SearchLabData.batchSize) runner.stop();
    });

    await runner.generate(SearchLabData.batchSize * 4);

    expect(runner.report, contains('Stopped after'));
    expect(
      await SearchLabData(db).countItems(),
      SearchLabData.batchSize,
      reason: 'the batch that was running was written whole',
    );
  });

  test('a second run cannot start while one is going on', () async {
    final first = runner.generate(SearchLabData.batchSize * 2);
    await runner.generate(SearchLabData.batchSize);
    await first;

    expect(await SearchLabData(db).countItems(), SearchLabData.batchSize * 2);
  });

  test('wiping empties the lab and takes the documents with it', () async {
    await runner.generate(30);
    expect((await search.watchIndexState().first).documents, 30);

    await runner.wipe();

    expect(runner.totals.values, everyElement(0));
    expect(runner.report, contains('removed 30 of them'));
    expect((await search.watchIndexState().first).documents, 0);
  });
}
