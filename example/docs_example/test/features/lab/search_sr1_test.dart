import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/test_database.dart';

/// SR-1 through the search engine's own seam (package round C,
/// `SearchEngine.simulateDamage`): the notes of the run's user behave as a
/// damaged index does — left out and named, reported once, built again by
/// the next pass — and no index table is touched. Round C's first SR-1
/// refused the notes' content instead, until the seam was there; the one
/// before emptied FTS5 shadow tables with SQL, every scenario user's (QA
/// round 3's N1).
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  test('SR-1: the notes of its own user look damaged — named, left out, '
      'reported once, built again — and no table is touched', () async {
    final scratch = createTestDatabase();
    addTearDown(scratch.close);
    final backend = FakeBackend();
    final runner = ScenarioRunner(
      db: scratch,
      backendUrl: 'http://backend.test',
      wipe: wipeSearchScenarioDatabase,
      client: backend.client,
    );
    final sr1 = searchScenarios.singleWhere(
      (scenario) => scenario.id == 'SR-1',
    );

    final outcome = await runner.run(sr1);

    expect(outcome.passed, isTrue, reason: outcome.details);
    // Named in words: a type's name is minified in the release build —
    // QA read "(minified:a3o)" (round 4, N28).
    expect(outcome.details, contains('(simulated damage)'));
    expect(outcome.details, isNot(contains('SimulatedIndexDamage')));
    expect(
      outcome.details,
      contains('Notes left out: their index is being repaired'),
    );
    expect(outcome.details, contains('reported once: [notes]'));
    expect(outcome.details, contains('built again: [notes]'));
    expect(outcome.details, contains('no index table touched'));
    expect(outcome.details, isNot(contains('refusal')));
  });
}
