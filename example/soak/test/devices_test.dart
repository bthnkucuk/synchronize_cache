import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:soak/src/device/device.dart';
import 'package:soak/src/orchestrator/options.dart';
import 'package:soak/src/orchestrator/run_context.dart';
import 'package:test/test.dart';

void main() {
  // Two devices' databases in one process, on purpose.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  // Two devices as the CLI runs them, but in this process (no Flutter: no
  // device host, no live feed) and on the demo backend's sync API served in
  // this process too (`--backend kinds`): they write, edit and sync, and a
  // convergence check finds the same rows on both and on the server.
  test('two devices converge', () async {
    final directory = await Directory.systemTemp.createTemp('soak_devices');
    addTearDown(() => directory.delete(recursive: true));
    final options = SoakOptions.parse([
      '--backend', 'kinds', '--report', directory.path, //
      '--sample', '500ms', '--heap-every', '1h', '--feed', 'none',
    ]);
    final lines = <String>[];
    final run = await RunContext.create(options, log: lines.add);
    await run.open();
    final links = await run.attach([
      for (var i = 0; i < 2; i++)
        run.deviceConfig(
          i,
          mission: 'soak',
          kinds: const ['todos', 'tags'],
          writesPerSecond: 10,
          editEvery: const Duration(milliseconds: 150),
          autoSync: const Duration(milliseconds: 300),
        ),
    ], (config) => SoakDevice(config: config, log: lines.add).run());
    await Future.wait([for (final link in links) link.next('started')]);
    await Future<void>.delayed(const Duration(seconds: 2));
    final convergence = await run.check(links, resume: false);
    expect(convergence.converged, isTrue, reason: '${convergence.toJson()}');
    final todos = convergence.kinds.firstWhere((k) => k.kind == 'todos');
    expect(todos.server.live, greaterThan(10));
    expect(todos.devices.keys, ['D1', 'D2']);
    await run.close();
    expect(File('${directory.path}/report.json').existsSync(), isTrue);
    expect(
      File('${directory.path}/summary.md').readAsStringSync(),
      contains('| yes |'),
    );
    // The samples came in, with the device's timers counted.
    expect(run.report.deviceSamples['D1'], isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 1)));
}
