@Tags(['soak'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:soak/src/orchestrator/cli.dart';
import 'package:test/test.dart';

void main() {
  // The CI smoke: the CLI as a user runs it — the demo backend with
  // `dart_frog dev`, two device processes with `flutter test` and the live
  // feed — for a minute, with a convergence check at the end. Needs
  // `dart_frog` and `flutter` (or fvm) on the PATH.
  test('a minute of two devices converges', () async {
    final directory = await Directory.systemTemp.createTemp('soak_smoke');
    addTearDown(() => directory.delete(recursive: true));
    final code = await runCli([
      '--devices', '2', '--minutes', '1', '--report', directory.path, //
    ]);
    final report = jsonDecode(
      File('${directory.path}/report.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final failed = [
      for (final verdict in report['verdicts']! as List<Object?>)
        if ((verdict! as Map)['passed'] != true) verdict,
    ];
    expect(failed, isEmpty);
    expect(code, 0);
    expect(
      (report['convergence']! as List).single,
      containsPair('converged', true),
    );
  }, timeout: const Timeout(Duration(minutes: 4)));
}
