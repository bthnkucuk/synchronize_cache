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

  group('an Android emulator', () {
    const serial = 'emulator-5554';
    const adb = '/sdk/platform-tools/adb';
    const package = 'com.offlinefirstsync.docs_example';
    late SimulatorHost android;
    var exitCodes = <String, int>{};

    setUp(() {
      exitCodes = {};
      android = SimulatorHost.of(
        const EmulatorDevice(serial: serial, adb: adb),
        screenshots: '/tmp/shots',
        run: (executable, arguments) async {
          final command = [executable, ...arguments].join(' ');
          done.add(command);
          final failing = exitCodes.entries
              .where((entry) => command.contains(entry.key))
              .map((entry) => entry.value)
              .firstOrNull;
          return ProcessResult(
            1,
            failing ?? 0,
            '',
            failing == null ? '' : 'no',
          );
        },
        send: (write) async {
          done.add('POST ${write.url} ${write.body}');
          return (200, '{"count":1}');
        },
        wait: (duration) async => now = now.add(duration),
        clock: () => now,
      );
    });

    Future<Response> ask(String method, String path, [Object? body]) async =>
        await android.handler(
          Request(
            method,
            Uri.parse('http://localhost$path'),
            body: body == null ? null : jsonEncode(body),
          ),
        );

    Future<Map<String, Object?>> onceDone(String kind, int id) async {
      for (var i = 0; i < 100; i++) {
        final trip = jsonDecode(
          await (await ask('GET', '/$kind/$id')).readAsString(),
        ) as Map<String, Object?>;
        if (trip['done'] == true) return trip;
        await Future<void>.delayed(Duration.zero);
      }
      fail('the $kind did not end');
    }

    List<String> stepsOf(Map<String, Object?> trip) => [
      for (final step in trip['steps']! as List)
        (step as Map)['step'] as String,
    ];

    test(
      'a trip: the launcher in front, the write the emulator addressed '
      "to 10.0.2.2 sent to this machine's 127.0.0.1, the app's icon",
      () async {
        final started = await ask('POST', '/trips', {
          'away': 8,
          'write': {
            'url': 'http://10.0.2.2:8080/simulate/seed',
            'body': '{"kind":"tags","count":1}',
          },
        });
        expect(started.statusCode, 201);
        final id =
            (jsonDecode(await started.readAsString()) as Map)['id'] as int;

        final trip = await onceDone('trips', id);

        expect(done, [
          '$adb -s $serial shell input keyevent KEYCODE_HOME',
          'POST http://127.0.0.1:8080/simulate/seed {"kind":"tags","count":1}',
          '$adb -s $serial shell am start -W -a android.intent.action.MAIN '
              '-c android.intent.category.LAUNCHER -n $package/.MainActivity',
        ]);
        expect(stepsOf(trip), [
          'another app in front',
          'the other device wrote',
          'the app back in front',
        ]);
      },
    );

    test('a drop: airplane mode on with the app in front, the write, off once '
        'the time is up — off also when a step failed', () async {
      for (final failing in [false, true]) {
        done.clear();
        if (failing) exitCodes = {'airplane-mode enable': 1};
        final started = await ask('POST', '/drops', {
          'away': 6,
          'writeAfter': 2,
          'write': {'url': 'http://10.0.2.2:8080/simulate/seed'},
        });
        expect(started.statusCode, 201);
        final id =
            (jsonDecode(await started.readAsString()) as Map)['id'] as int;

        final drop = await onceDone('drops', id);

        expect(done, [
          '$adb -s $serial shell cmd connectivity airplane-mode enable',
          'POST http://127.0.0.1:8080/simulate/seed ',
          '$adb -s $serial shell cmd connectivity airplane-mode disable',
        ]);
        expect(stepsOf(drop), [
          'the network off (airplane mode)',
          'the other device wrote',
          'the network back',
        ]);
        expect(
          [for (final step in drop['steps']! as List) (step as Map)['ok']],
          [!failing, true, true],
        );
      }
    });

    test("a key and the app's link, as the device's own: the link quoted "
        "for the device's shell; nothing else", () async {
      final key = await ask('POST', '/keys', {'key': 'KEYCODE_BACK'});
      expect(key.statusCode, 200);
      final link = await ask('POST', '/links', {
        'url': 'docsexample:///app/lab/sync?run=all',
      });
      expect(link.statusCode, 200);
      final front = await ask('POST', '/front');
      expect(front.statusCode, 200);
      expect(done, [
        '$adb -s $serial shell input keyevent KEYCODE_BACK',
        '$adb -s $serial shell am start -W -a android.intent.action.VIEW '
            "-d 'docsexample:///app/lab/sync?run=all' $package",
        '$adb -s $serial shell am start -W -a android.intent.action.MAIN '
            '-c android.intent.category.LAUNCHER -n $package/.MainActivity',
      ]);

      for (final (path, body) in [
        ('/keys', {'key': 'BACK; reboot'}),
        ('/keys', {'key': 4}),
        ('/links', {'url': 'https://example.com/'}),
        ('/links', {'url': "docsexample:///app'; reboot; '"}),
      ]) {
        expect(
          (await ask('POST', path, body)).statusCode,
          400,
          reason: '$body',
        );
      }
      expect(done, hasLength(3));
    });

    test(
      'a screenshot: taken on the device, pulled where it was told',
      () async {
        final shot = await ask('POST', '/screenshots', {'name': '05_todos'});
        expect(shot.statusCode, 201);
        expect(done, [
          '$adb -s $serial shell screencap -p '
              '/data/local/tmp/simulator_host_shot.png',
          '$adb -s $serial pull /data/local/tmp/simulator_host_shot.png '
              '/tmp/shots/05_todos.png',
        ]);
      },
    );

    test('says which emulator it drives; a simulator takes no drop, key or '
        'link', () async {
      expect(jsonDecode(await (await ask('GET', '/')).readAsString()), {
        'platform': 'android',
        'serial': serial,
        'package': package,
      });
      for (final (path, body) in [
        ('/drops', {'away': 3}),
        ('/keys', {'key': 'KEYCODE_BACK'}),
        ('/links', {'url': 'docsexample:///app/todos'}),
      ]) {
        expect((await call('POST', path, body)).statusCode, 409, reason: path);
      }
      expect(
        (await call('POST', '/trips', {
          'write': {'url': 'http://10.0.2.2:8080/simulate/seed'},
        })).statusCode,
        400,
        reason: "10.0.2.2 is an emulator's name for the Mac, not a simulator's",
      );
      expect(done, isEmpty);
    });
  });
}
