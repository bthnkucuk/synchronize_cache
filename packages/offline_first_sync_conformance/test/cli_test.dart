import 'dart:convert';
import 'dart:io';

import 'package:offline_first_sync_conformance/src/cli.dart';
import 'package:test/test.dart';

import 'support/fake_server.dart';
import 'support/harness.dart';

/// The command line: its flags, its exit codes, its files.
void main() {
  Future<(int, String, String)> cli(
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await runCli(
      arguments,
      out: out,
      err: err,
      environment: environment,
    );
    return (code, out.toString(), err.toString());
  }

  test('--help: the usage, exit 0', () async {
    final (code, out, _) = await cli(['--help']);
    expect(code, 0);
    expect(out, contains('--base-url'));
    expect(out, contains('--throttle'));
  });

  test('--list: every check and its group', () async {
    final (code, out, _) = await cli(['--list']);
    expect(code, 0);
    expect(out, contains('paging.walk'));
    expect(out, contains('client.full-resync'));
  });

  test('usage errors exit 64 and say what is wrong', () async {
    for (final (arguments, says) in [
      (<String>[], '--base-url is required'),
      (['--base-url', 'http://localhost:1'], '--token'),
      (
        ['--base-url', 'http://localhost:1', '--token', 't', '--sample', '[1]'],
        'must be a JSON object',
      ),
      (
        ['--base-url', 'http://localhost:1', '--token', 't', '--only', 'pagin'],
        'names no check: pagin',
      ),
      (
        ['--base-url', 'http://localhost:1', '--token', 't', '--throttle', 'x'],
        '--throttle',
      ),
      (['--feed', 'sse'], '"sse" is not an allowed value'),
    ]) {
      final (code, _, err) = await cli(arguments);
      expect(code, usageError, reason: '$arguments');
      expect(err, contains(says), reason: '$arguments');
    }
  });

  test('a run that passes: exit 0, a line per check, the reports '
      'written; the token from the environment', () async {
    final server = await fakeServer();
    final directory = await Directory.systemTemp.createTemp('conformance_cli');
    addTearDown(() => directory.delete(recursive: true));
    final (code, out, err) = await cli(
      [
        '--base-url',
        server.baseUrl.toString(),
        '--only',
        'health,paging.walk',
        '--report',
        '${directory.path}/report.md',
        '--json',
        '${directory.path}/report.json',
        '--verbose',
      ],
      environment: {'CONFORMANCE_TOKEN': FakeServer.token},
    );
    expect(code, 0, reason: '$out\n$err');
    expect(out, contains('PASS  health'));
    expect(out, contains('PASS  paging.walk'));
    expect(out, contains('GET /todos?updatedSince='));
    expect(out, contains('2 PASS · 0 FAIL · 0 SKIP'));
    expect(
      await File('${directory.path}/report.md').readAsString(),
      contains('## The HTTP contract'),
    );
    final json = jsonDecode(
      await File('${directory.path}/report.json').readAsString(),
    ) as Map<String, dynamic>;
    expect(json['passed'], isTrue);
  });

  test('a run with a FAIL: exit 1, and what to fix first', () async {
    final server = await fakeServer({Fault.staleApplied});
    final (code, out, _) = await cli([
      '--base-url',
      server.baseUrl.toString(),
      '--token',
      FakeServer.token,
      '--only',
      'upsert.stale-base',
    ]);
    expect(code, 1);
    expect(out, contains('FAIL  upsert.stale-base'));
    expect(out, contains('What to fix first:'));
    expect(out, contains('1. upsert.stale-base'));
  });
}
