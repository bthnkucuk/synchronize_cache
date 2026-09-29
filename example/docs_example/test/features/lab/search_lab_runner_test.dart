import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/lab/cubit/search_lab_runner.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/search_harness.dart';
import '../../helpers/test_database.dart';

/// The generator has one owner — the session's runner — which both the
/// search tab and the Search lab drive. What it has to get right is the
/// state around a run: what is going on, how far it is, and what it did.
/// Ported from the earlier demo's `search_lab_runner_test.dart`.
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
    await runner.close();
    search.dispose();
    await db.close();
  });

  test('a run writes the rows, indexes them and reports both', () async {
    await runner.generate(30);

    expect(runner.value.running, isFalse);
    expect(runner.value.totals, {'articles': 4, 'quotes': 13, 'messages': 13});
    expect(runner.value.report, contains('Wrote 30 items'));
    expect(runner.value.report, contains('documents/s'));
    expect(await hitIds(search, markerWord), isEmpty);

    final state = await search.watchIndexState().first;
    expect(state.documents, 30);
    expect(state.isUpToDate, isTrue);
  });

  test('a run of one item says it in the singular', () async {
    await runner.generate(1);

    final report = runner.value.report!;
    expect(report, contains('Wrote 1 item ('));
    expect(report, contains('Indexing finished 1 document in'));
    expect(report, isNot(matches(RegExp(r'\b1 (?!ms\b)[a-z]+s\b'))));
  });

  test('progress is reported while the run is going on', () async {
    final seen = <double?>[];
    final stop = runner.state.subscribe((run) => seen.add(run.progress));
    addTearDown(stop);

    await runner.generate(SearchLabData.batchSize * 2);

    expect(seen, contains(0), reason: 'the run starts at nothing written');
    expect(seen, contains(0.5));
    expect(runner.value.progress, isNull, reason: 'nothing runs any more');
  });

  test('stop ends the run after the batch it is writing', () async {
    final stop = runner.state.subscribe((run) {
      if (run.written >= SearchLabData.batchSize) runner.stop();
    });
    addTearDown(stop);

    await runner.generate(SearchLabData.batchSize * 4);

    expect(runner.value.report, contains('Stopped after'));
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

    expect(runner.value.totals.values, everyElement(0));
    expect(runner.value.report, contains('removed 30 of them'));
    expect((await search.watchIndexState().first).documents, 0);
  });

  test('indexing while writing is a choice made before a run, not during '
      'one', () async {
    runner.setIndexWhileWriting(enabled: true);
    expect(runner.value.indexWhileWriting, isTrue);

    final run = runner.generate(SearchLabData.batchSize);
    runner.setIndexWhileWriting(enabled: false);
    expect(runner.value.indexWhileWriting, isTrue);
    await run;
    expect(runner.value.report, contains('indexing as they went'));
  });

  test('closed — a switch of user — it stops the run after its batch and '
      'waits for it', () async {
    final run = runner.generate(SearchLabData.batchSize * 4);
    await Future<void>.delayed(Duration.zero);
    await runner.close();
    await run;

    expect(runner.isClosed, isTrue);
    expect(
      await SearchLabData(db).countItems(),
      lessThan(SearchLabData.batchSize * 4),
    );
  });
}
