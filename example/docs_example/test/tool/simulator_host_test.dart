import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf/shelf.dart';

import '../../tool/simulator_host.dart';

/// `tool/simulator_host.dart`: the Mac's side of the device tests — another
/// app in front of the app, the other device's write while it is away, the
/// app back — in that order, each step said with its time.
void main() {
  const udid = '47BC5ED5-6854-4C8B-86D3-33E0548F49D9';
  late DateTime now;
  late List<String> done;
  late SimulatorHost host;

  setUp(() {
    now = DateTime.utc(2026, 10, 1, 12);
    done = [];
    host = SimulatorHost(
      udid: udid,
      run: (executable, arguments) async {
        done.add([executable, ...arguments].join(' '));
        return ProcessResult(1, 0, '', '');
      },
      send: (write) async {
        done.add('POST ${write.url} ${write.headers} ${write.body}');
        return (200, '{"count":1}');
      },
      wait: (duration) async => now = now.add(duration),
      clock: () => now,
    );
  });

  Future<Response> call(String method, String path, [Object? body]) async =>
      await host.handler(
        Request(
          method,
          Uri.parse('http://localhost$path'),
          body: body == null ? null : jsonEncode(body),
        ),
      );

  Future<Map<String, Object?>> tripOnceDone(int id) async {
    for (var i = 0; i < 100; i++) {
      final trip = jsonDecode(
        await (await call('GET', '/trips/$id')).readAsString(),
      ) as Map<String, Object?>;
      if (trip['done'] == true) return trip;
      await Future<void>.delayed(Duration.zero);
    }
    fail('the trip did not end');
  }

  test('a trip: Safari in front, the write while away, the app back', () async {
    final started = await call('POST', '/trips', {
      'away': 8,
      'writeAfter': 2,
      'write': {
        'url': 'http://localhost:8080/simulate/seed',
        'headers': {'X-Device-Id': 'LAB'},
        'body': '{"kind":"tags","count":1}',
      },
    });
    expect(started.statusCode, 201);
    final id = (jsonDecode(await started.readAsString()) as Map)['id'] as int;

    final trip = await tripOnceDone(id);

    expect(done, [
      'xcrun simctl openurl $udid https://example.com',
      'POST http://localhost:8080/simulate/seed {X-Device-Id: LAB} '
          '{"kind":"tags","count":1}',
      'xcrun simctl launch $udid com.offlinefirstsync.docsExample',
    ]);
    final steps = [
      for (final step in trip['steps']! as List)
        (step as Map)['step'] as String,
    ];
    expect(steps, [
      'another app in front',
      'the other device wrote',
      'the app back in front',
    ]);
    final at = [
      for (final step in trip['steps']! as List)
        DateTime.fromMillisecondsSinceEpoch((step as Map)['at'] as int),
    ];
    expect(at[1].difference(at[0]), const Duration(seconds: 2));
    expect(at[2].difference(at[0]), const Duration(seconds: 8));
    expect(
      [for (final step in trip['steps']! as List) (step as Map)['ok']],
      [true, true, true],
    );
  });

  test('a trip without a write is away and back', () async {
    final started = await call('POST', '/trips', {'away': 3});
    final id = (jsonDecode(await started.readAsString()) as Map)['id'] as int;

    await tripOnceDone(id);

    expect(done, [
      'xcrun simctl openurl $udid https://example.com',
      'xcrun simctl launch $udid com.offlinefirstsync.docsExample',
    ]);
  });

  test(
    'refuses a write to another machine, and times it cannot keep',
    () async {
      for (final body in [
        {
          'write': {'url': 'https://api.example.com/simulate/seed'},
        },
        {'away': 2, 'writeAfter': 3},
        {'away': 0},
        {'away': 'soon'},
      ]) {
        expect(
          (await call('POST', '/trips', body)).statusCode,
          400,
          reason: '$body',
        );
      }
      expect(done, isEmpty);
    },
  );

  test(
    'takes a screenshot where it was told, under the name asked for',
    () async {
      final shots = SimulatorHost(
        udid: udid,
        screenshots: '/tmp/shots',
        run: (executable, arguments) async {
          done.add([executable, ...arguments].join(' '));
          return ProcessResult(1, 0, '', '');
        },
      );
      Future<Response> shoot(String name) async => await shots.handler(
        Request(
          'POST',
          Uri.parse('http://localhost/screenshots'),
          body: jsonEncode({'name': name}),
        ),
      );

      expect((await shoot('05_todos')).statusCode, 201);
      expect(done, [
        'xcrun simctl io $udid screenshot /tmp/shots/05_todos.png',
      ]);
      for (final name in ['../escape', 'Big', '', 'a/b']) {
        expect((await shoot(name)).statusCode, 400, reason: name);
      }
      expect(
        (await call('POST', '/screenshots', {'name': 'x'})).statusCode,
        409,
        reason: 'a host started without --screenshots takes none',
      );
      expect(done, hasLength(1));
    },
  );

  test(
    'says which simulator it drives, and a trip it never made is a 404',
    () async {
      final about =
          jsonDecode(await (await call('GET', '/')).readAsString()) as Map;
      expect(about, {
        'udid': udid,
        'bundleId': 'com.offlinefirstsync.docsExample',
      });
      expect((await call('GET', '/trips/7')).statusCode, 404);
    },
  );
}
