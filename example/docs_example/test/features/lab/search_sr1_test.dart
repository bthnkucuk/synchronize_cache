import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:docs_example/features/lab/data/scenarios/search_scenarios.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/test_database.dart';

/// SR-1: damaging this run's user's notes index leaves the notes out and named
/// in `failedKinds`, reports them once, and rebuilds them on the next pass,
/// without touching any other user's index table.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  test(
    'SR-1: this user\'s damaged notes index is named, left out, '
    'reported once, built again — and other users\' tables stay untouched',
    () async {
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
      expect(outcome.details, contains('(damaged index)'));
      expect(
        outcome.details,
        contains('Notes left out: their index is being repaired'),
      );
      expect(outcome.details, contains('reported once: [notes]'));
      expect(outcome.details, contains('built again: [notes]'));
      expect(outcome.details, contains('none of them touched'));
      expect(outcome.details, isNot(contains('refusal')));
    },
  );
}
