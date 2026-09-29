import 'dart:io';

import 'package:docs_example/features/lab/data/scenarios/scenario.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_backend.dart';
import '../../helpers/test_database.dart';

/// QA round 4's N28 (proposal EV-1): the release web build is minified, so
/// a type's name in a string reads `minified:a3o` — SR-1's evidence named
/// the failure it saw by its `runtimeType` — and an object without a
/// `toString` of its own reads `Instance of '…'`. The evidence is what QA
/// reads, in the release build.
void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  Future<ScenarioOutcome> run(ScenarioOutcome outcome) async {
    final scratch = createTestDatabase();
    addTearDown(scratch.close);
    final runner = ScenarioRunner(
      db: scratch,
      backendUrl: 'http://backend.test',
      wipe: (_) async {},
      client: FakeBackend().client,
    );
    addTearDown(runner.close);
    return runner.run(
      Scenario(
        id: 'EV-1',
        title: 'Evidence',
        expectation: 'reads in words',
        run: (_) async => outcome,
      ),
    );
  }

  test('an outcome whose evidence names a minified type, or an object by '
      'its default toString, fails — and says why', () async {
    final minified = await run(
      const ScenarioOutcome.pass('failedKinds [notes] (minified:a3o)'),
    );
    expect(minified.passed, isFalse);
    expect(minified.details, contains('minified:a3o'));
    expect(minified.details, contains('the release build'));

    final instance = await run(
      const ScenarioOutcome.pass("resolved: Instance of 'ConflictResolved'"),
    );
    expect(instance.passed, isFalse);

    final words = await run(
      const ScenarioOutcome.pass('failedKinds [notes] (simulated damage)'),
    );
    expect(words.passed, isTrue);
    expect(words.details, 'failedKinds [notes] (simulated damage)');
  });

  // Where a type name could reach a string of the app — evidence, a log
  // line, a message — it is named in words. A `runtimeType` in a string is
  // one of the minified build's; a debug-only line says so.
  test('no runtimeType is written into a string in lib, but in debug-only '
      'lines', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final lines = file.readAsLinesSync();
      for (final (index, line) in lines.indexed) {
        final code = line.trimLeft();
        if (code.startsWith('//')) continue;
        if (!RegExp(r'\$\{?[\w?.!]*runtimeType').hasMatch(line)) continue;
        // `debug ? '${bloc.runtimeType}' : …`, and a comparison with a
        // name made the same way: never shown in the release build.
        if (line.contains('debug ?') || line.contains("== '\${")) continue;
        found.add('${file.path}:${index + 1}: ${code.trim()}');
      }
    }
    expect(found, isEmpty);
  });
}
