import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/scenarios/scenario.dart';
import 'package:todo_advanced_frontend/scenarios/search_scenarios.dart';

import '../helpers/test_database.dart';

/// The search scenarios that need nothing but a database, run the way the
/// Search lab runs them — the others talk to the backend, and are proven
/// against it by hand.
void main() {
  test('S8 passes: the channels come from the data, and a #tag narrows the '
      'search', () async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final s8 = searchScenarios.singleWhere((scenario) => scenario.id == 'S8');

    final outcome = await s8.run(
      ScenarioContext(
        db: db,
        backendUrl: 'http://localhost:0',
        user: 'alice',
        token: 'unused',
      ),
    );

    expect(outcome.passed, isTrue, reason: outcome.details);
    expect(
      outcome.details,
      contains('scopesOf(messages) is [destek, duyurular, random]'),
    );
  });
}
