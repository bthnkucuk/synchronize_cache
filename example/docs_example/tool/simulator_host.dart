/// The Mac's side of the device tests (`integration_test/`) on an iOS
/// simulator or an Android emulator: what a test running inside the app
/// cannot do from there — put another app in front of it and bring it
/// back, with the Lab's other device writing on the backend while it is
/// away; and, on Android, what only the device's shell can do: drop the
/// network for real, press a key, open a link from outside the app.
///
/// A trip on iOS is `xcrun simctl openurl <udid> https://example.com`
/// (Safari comes to the front: the app goes to the background for real —
/// `applicationDidEnterBackground` and friends), then, a moment later, the
/// request the test handed over (the other device's write), and at the end
/// `xcrun simctl launch <udid> <bundle id>`, which brings the app back. On
/// Android it is `adb shell input keyevent KEYCODE_HOME` (the launcher in
/// front: `onPause`, `onStop`) and `adb shell am start` with the launcher's
/// intent, as a tap on the app's icon brings its task back. The app's
/// process may be suspended or frozen meanwhile, so the write cannot come
/// from the app; it comes from here.
///
/// ```sh
/// fvm dart run tool/simulator_host.dart --udid <udid>   # prints its URL
/// fvm flutter test integration_test -d <udid> \
///   --dart-define=SIMULATOR_HOST=http://localhost:<port>
///
/// fvm dart run tool/simulator_host.dart --platform android \
///   --serial emulator-5554
/// fvm flutter test integration_test -d emulator-5554 \
///   --dart-define=SIMULATOR_HOST=http://10.0.2.2:<port> \
///   --dart-define=BACKEND_URL=http://10.0.2.2:8080
/// ```
///
/// The emulator reaches this machine as `10.0.2.2`, its alias for the
/// Mac's own `127.0.0.1`, where the host listens; `--url-file` writes the
/// address the device uses.
///
/// With `--screenshots <dir>`, `POST /screenshots` `{"name": "05_todos"}`
/// takes one (`xcrun simctl io <udid> screenshot <dir>/05_todos.png`; on
/// Android `adb shell screencap` and `adb pull`) and answers once it is
/// written: a test asks for it when the screen shows what it should.
///
/// `POST /trips` `{"away": 8, "writeAfter": 2, "write": {"url": …,
/// "headers": {…}, "body": "…"}}` answers `201 {"id": 1}` at once and makes
/// the trip; `GET /trips/1` says how it went, step by step, each with the
/// time it happened (milliseconds since the epoch — the simulator's and the
/// emulator's clocks are the Mac's). The write may go to this machine only
/// (`localhost`, `127.0.0.1`, and the emulator's `10.0.2.2`, sent to
/// `127.0.0.1`): it is the demo backend's, not anybody's.
///
/// Android only — a simulator's network is the Mac's, and a link from
/// outside meets iOS's "Open in…?" prompt, which nobody answers headless:
///
/// - `POST /drops`, the same body as a trip's: airplane mode on (`adb shell
///   cmd connectivity airplane-mode enable`) while the app stays in front,
///   the write meanwhile, airplane mode off once `away` has passed — always,
///   also when a step failed. `GET /drops/<id>` says how it went;
/// - `POST /keys` `{"key": "KEYCODE_BACK"}`: the key, as the device's own
///   (`adb shell input keyevent`), answered once it was sent;
/// - `POST /links` `{"url": "docsexample:///app/todos"}`: the app's link as
///   another app opens it — `adb shell am start` with the intent's action
///   `android.intent.action.VIEW`, the link as its data, the app's package.
///
/// `POST /front` brings the app back in front now, on either.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main(List<String> args) async {
  final HostDevice device;
  switch (_option(args, 'platform') ?? 'ios') {
    case 'ios':
      final udid = _option(args, 'udid');
      if (udid == null || udid.isEmpty) {
        stderr.writeln(
          'Which simulator? --udid <udid> (xcrun simctl list devices booted)',
        );
        exitCode = 64;
        return;
      }
      device = SimulatorDevice(
        udid: udid,
        bundleId: _option(args, 'bundle') ?? SimulatorDevice.defaultBundleId,
      );
    case 'android':
      final serial = _option(args, 'serial');
      if (serial == null || serial.isEmpty) {
        stderr.writeln('Which emulator? --serial <serial> (adb devices)');
        exitCode = 64;
        return;
      }
      device = EmulatorDevice(
        serial: serial,
        package: _option(args, 'package') ?? EmulatorDevice.defaultPackage,
        adb: _option(args, 'adb') ?? 'adb',
      );
    case final other:
      stderr.writeln('--platform ios or android, not $other');
      exitCode = 64;
      return;
  }
  final host = SimulatorHost.of(
    device,
    screenshots: _option(args, 'screenshots'),
  );
  final server = await shelf_io.serve(
    host.handler,
    InternetAddress.loopbackIPv4,
    int.parse(_option(args, 'port') ?? '0'),
  );
  final url = device.hostUrl(server.port);
  final urlFile = _option(args, 'url-file');
  if (urlFile != null) File(urlFile).writeAsStringSync(url);
  stdout.writeln('Simulator host for ${device.id} on $url');
}

/// Runs a command on the Mac: `xcrun simctl …`, `adb …`.
typedef RunCommand = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Sends the other device's write: its status and body.
typedef SendWrite = Future<(int, String)> Function(TripWrite write);

/// A command the host runs: the executable and its arguments.
typedef HostCommand = (String, List<String>);

/// The device the host drives, and what each of its steps is there.
sealed class HostDevice {
  const new();

  /// The simulator's udid, the emulator's serial.
  String get id;

  /// What `GET /` says about it.
  Map<String, String> describe();

  /// The address the device reaches the host at, listening on [port].
  String hostUrl(int port);

  /// Another app in front of the app.
  HostCommand get anotherAppInFront;

  /// The app back in front, as a tap on its icon brings it.
  HostCommand get appBack;

  /// The commands that leave a screenshot at [path], in order.
  List<HostCommand> screenshot(String path);

  /// [url] as this machine sends it, or `null` when it is not this
  /// machine's.
  Uri? onThisMachine(Uri url) =>
      const {'localhost', '127.0.0.1'}.contains(url.host) ? url : null;
}

/// An iOS simulator, through `xcrun simctl`.
final class SimulatorDevice extends HostDevice {
  const new({required this.udid, this.bundleId = defaultBundleId});

  /// The app of `ios/Runner`: `PRODUCT_BUNDLE_IDENTIFIER`.
  static const defaultBundleId = 'com.offlinefirstsync.docsExample';

  /// What comes to the front while the app is away: Safari, which opens
  /// https URLs.
  static const otherApp = 'https://example.com';

  final String udid;
  final String bundleId;

  @override
  String get id => udid;

  @override
  Map<String, String> describe() => {'udid': udid, 'bundleId': bundleId};

  @override
  String hostUrl(int port) => 'http://localhost:$port';

  @override
  HostCommand get anotherAppInFront =>
      ('xcrun', ['simctl', 'openurl', udid, otherApp]);

  @override
  HostCommand get appBack => ('xcrun', ['simctl', 'launch', udid, bundleId]);

  @override
  List<HostCommand> screenshot(String path) => [
    ('xcrun', ['simctl', 'io', udid, 'screenshot', path]),
  ];
}

/// An Android emulator, through `adb -s <serial>`.
final class EmulatorDevice extends HostDevice {
  const new({
    required this.serial,
    this.package = defaultPackage,
    this.adb = 'adb',
  });

  /// The app of `android/app`: its `applicationId`.
  static const defaultPackage = 'com.offlinefirstsync.docs_example';

  /// The emulator's own name for the machine it runs on: the Mac's
  /// `127.0.0.1`.
  static const machine = '10.0.2.2';

  /// Where a screenshot waits on the device until it is pulled.
  static const _shotOnDevice = '/data/local/tmp/simulator_host_shot.png';

  final String serial;
  final String package;

  /// The SDK's `adb`: on the `PATH` unless told where.
  final String adb;

  @override
  String get id => serial;

  @override
  Map<String, String> describe() => {
    'platform': 'android',
    'serial': serial,
    'package': package,
  };

  @override
  String hostUrl(int port) => 'http://$machine:$port';

  HostCommand _shell(List<String> command) =>
      (adb, ['-s', serial, 'shell', ...command]);

  @override
  HostCommand get anotherAppInFront =>
      _shell(['input', 'keyevent', 'KEYCODE_HOME']);

  @override
  HostCommand get appBack => _shell([
    'am',
    'start',
    '-W',
    '-a',
    'android.intent.action.MAIN',
    '-c',
    'android.intent.category.LAUNCHER',
    '-n',
    '$package/.MainActivity',
  ]);

  @override
  List<HostCommand> screenshot(String path) => [
    _shell(['screencap', '-p', _shotOnDevice]),
    (adb, ['-s', serial, 'pull', _shotOnDevice, path]),
  ];

  /// Airplane mode on — every network of the device off — or off again.
  HostCommand airplaneMode({required bool on}) => _shell([
    'cmd',
    'connectivity',
    'airplane-mode',
    if (on) 'enable' else 'disable',
  ]);

  /// [key] pressed, as the device's own key.
  HostCommand key(String key) => _shell(['input', 'keyevent', key]);

  /// [link] opened as another app opens it. The device's shell reads the
  /// command line again: the link is quoted for it.
  HostCommand link(Uri link) => _shell([
    'am',
    'start',
    '-W',
    '-a',
    'android.intent.action.VIEW',
    '-d',
    "'$link'",
    package,
  ]);

  /// The emulator's address of this machine is `127.0.0.1` here.
  @override
  Uri? onThisMachine(Uri url) => url.host == machine
      ? url.replace(host: '127.0.0.1')
      : super.onThisMachine(url);
}

/// One step of a trip, as it went.
final class const TripStep({
  required final String step,
  required final DateTime at,
  required final bool ok,
  final String detail = '',
}) {
  Map<String, Object> toJson() => {
    'step': step,
    'at': at.millisecondsSinceEpoch,
    'ok': ok,
    'detail': detail,
  };
}

/// The request the Lab's other device sends while the app is away.
final class const TripWrite({
  required final Uri url,
  final Map<String, String> headers = const {},
  final String body = '',
}) {
  /// [json] as a test sent it, or a [FormatException] saying what is wrong.
  /// [device] says which addresses are this machine's (`localhost` and
  /// `127.0.0.1`, and an emulator's `10.0.2.2`) and how they are sent.
  factory fromJson(Object? json, {HostDevice? device}) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('write: an object');
    }
    final given = Uri.tryParse(json['url'] as String? ?? '');
    final url = given == null
        ? null
        : (device ?? const SimulatorDevice(udid: '')).onThisMachine(given);
    if (url == null) {
      throw FormatException(
        'write.url: an address on this machine (localhost, 127.0.0.1'
        '${device is EmulatorDevice ? ', ${EmulatorDevice.machine}' : ''})',
      );
    }
    final headers = json['headers'] ?? const <String, Object?>{};
    if (headers is! Map<String, Object?>) {
      throw const FormatException('write.headers: an object of strings');
    }
    return TripWrite(
      url: url,
      headers: {
        for (final MapEntry(:key, :value) in headers.entries) key: '$value',
      },
      body: json['body'] as String? ?? '',
    );
  }
}

/// The trips of one simulator or emulator, served over HTTP ([handler]).
final class SimulatorHost {
  /// An iOS simulator's host — [run] runs `xcrun`, [send] the write, [wait]
  /// the pauses: the real ones unless a test hands in its own.
  factory({
    required String udid,
    String bundleId = SimulatorDevice.defaultBundleId,
    String? screenshots,
    RunCommand? run,
    SendWrite? send,
    Future<void> Function(Duration)? wait,
    DateTime Function()? clock,
  }) => SimulatorHost.of(
    SimulatorDevice(udid: udid, bundleId: bundleId),
    screenshots: screenshots,
    run: run,
    send: send,
    wait: wait,
    clock: clock,
  );

  /// The host of [device], a simulator or an emulator.
  new of(
    this.device, {
    this.screenshots,
    RunCommand? run,
    SendWrite? send,
    Future<void> Function(Duration)? wait,
    DateTime Function()? clock,
  }) : _run = run ?? Process.run,
       _send = send ?? _post,
       _wait = wait ?? Future<void>.delayed,
       _now = clock ?? DateTime.now;

  final HostDevice device;

  /// Where `POST /screenshots` writes; `null` refuses them.
  final String? screenshots;

  final RunCommand _run;
  final SendWrite _send;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _now;

  final Map<int, _Trip> _trips = {};
  int _lastId = 0;

  /// How long after its answer a drop takes the network away.
  static const dropLead = Duration(seconds: 1);

  /// `POST /trips`, `GET /trips/<id>`, `POST /screenshots`, `POST /front`,
  /// on Android `POST /drops`, `GET /drops/<id>`, `POST /keys`, `POST
  /// /links` — and `GET /`, which device this is about.
  Handler get handler => (request) async {
    final segments = request.url.pathSegments;
    final post = request.method == 'POST';
    if (segments.isEmpty && request.method == 'GET') {
      return _json(200, device.describe());
    }
    if (segments.length == 1 && post) {
      final body = await request.readAsString();
      switch (segments.single) {
        case 'trips':
          return _start(body, drop: false);
        case 'drops':
          return _start(body, drop: true);
        case 'screenshots':
          return _screenshot(body);
        case 'keys':
          return _key(body);
        case 'links':
          return _link(body);
        case 'front':
          return _front();
      }
    }
    if (segments.length == 2 &&
        (segments.first == 'trips' || segments.first == 'drops') &&
        request.method == 'GET') {
      final trip = _trips[int.tryParse(segments.last)];
      if (trip == null) return _json(404, {'error': 'No such trip'});
      return _json(200, trip.toJson());
    }
    return _json(404, {
      'error':
          'POST /trips, GET /trips/<id>, POST /screenshots, POST /front; '
          'on Android POST /drops, GET /drops/<id>, POST /keys, POST /links',
    });
  };

  static final _shotName = RegExp(r'^[0-9a-z][0-9a-z_-]{0,59}$');
  static final _keyName = RegExp(r'^KEYCODE_[A-Z0-9_]{1,40}$');

  /// The device as an emulator, or why a simulator cannot do [what].
  (EmulatorDevice?, Response?) _android(String what) => switch (device) {
    final EmulatorDevice emulator => (emulator, null),
    SimulatorDevice() => (
      null,
      _json(409, {
        'error':
            '$what: Android only — a simulator has the Mac\'s network, no '
            'keys of its own, and iOS asks "Open in…?" for a link from '
            'outside',
      }),
    ),
  };

  Future<Response> _screenshot(String body) async {
    final directory = screenshots;
    if (directory == null) {
      return _json(409, {'error': 'started without --screenshots <dir>'});
    }
    final Object? name;
    try {
      name = (jsonDecode(body) as Map<String, Object?>)['name'];
    } on Object {
      return _json(400, {'error': '{"name": "05_todos"}'});
    }
    if (name is! String || !_shotName.hasMatch(name)) {
      return _json(400, {'error': 'name: 0-9, a-z, "_" and "-"'});
    }
    final path = '$directory/$name.png';
    for (final (executable, arguments) in device.screenshot(path)) {
      final result = await _run(executable, arguments);
      if (result.exitCode != 0) {
        return _json(502, {'error': '${result.stderr}'.trim()});
      }
    }
    return _json(201, {'path': path});
  }

  Future<Response> _key(String body) async {
    final (emulator, refused) = _android('POST /keys');
    if (emulator == null) return refused!;
    final Object? key;
    try {
      key = (jsonDecode(body) as Map<String, Object?>)['key'];
    } on Object {
      return _json(400, {'error': '{"key": "KEYCODE_BACK"}'});
    }
    if (key is! String || !_keyName.hasMatch(key)) {
      return _json(400, {'error': 'key: KEYCODE_ and A-Z, 0-9, "_"'});
    }
    return _once(emulator.key(key), 'the key $key');
  }

  Future<Response> _link(String body) async {
    final (emulator, refused) = _android('POST /links');
    if (emulator == null) return refused!;
    final Uri? link;
    try {
      final url = (jsonDecode(body) as Map<String, Object?>)['url'];
      link = url is String ? Uri.tryParse(url) : null;
    } on Object {
      return _json(400, {'error': '{"url": "docsexample:///app/todos"}'});
    }
    // The device's shell reads it again, quoted: nothing that ends the
    // quote, and only the app's own links.
    if (link == null ||
        link.scheme != 'docsexample' ||
        '$link'.contains("'") ||
        '$link'.contains(r'\')) {
      return _json(400, {'error': 'url: a docsexample: link'});
    }
    return _once(emulator.link(link), 'the link $link');
  }

  Future<Response> _front() => _once(device.appBack, 'the app back in front');

  /// Runs [command] and answers with how it went, once it is over.
  Future<Response> _once(HostCommand command, String what) async {
    final step = await _step(what, command);
    return _json(step.ok ? 200 : 502, step.toJson());
  }

  Response _start(String body, {required bool drop}) {
    final EmulatorDevice? emulator;
    if (drop) {
      final (android, refused) = _android('POST /drops');
      if (android == null) return refused!;
      emulator = android;
    } else {
      emulator = null;
    }
    final Duration away;
    final Duration writeAfter;
    final TripWrite? write;
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, Object?>) {
        throw const FormatException('an object');
      }
      away = _seconds(json['away'], 'away', fallback: 6);
      writeAfter = _seconds(json['writeAfter'], 'writeAfter', fallback: 2);
      if (writeAfter >= away) {
        throw const FormatException('writeAfter: less than away');
      }
      write = json['write'] == null
          ? null
          : TripWrite.fromJson(json['write'], device: device);
    } on FormatException catch (error) {
      return _json(400, {'error': error.message});
    }
    final trip = _trips[++_lastId] = _Trip(_lastId);
    unawaited(
      emulator == null
          ? _make(trip, away: away, writeAfter: writeAfter, write: write)
          : _drop(
              trip,
              emulator,
              away: away,
              writeAfter: writeAfter,
              write: write,
            ),
    );
    return _json(201, {'id': trip.id});
  }

  /// Another app in front; [write] after [writeAfter]; the app back once
  /// [away] has passed since it left.
  Future<void> _make(
    _Trip trip, {
    required Duration away,
    required Duration writeAfter,
    required TripWrite? write,
  }) async {
    try {
      final left = _now();
      trip.add(await _step('another app in front', device.anotherAppInFront));
      await _meanwhile(trip, left, away, writeAfter, write);
      trip.add(await _step('the app back in front', device.appBack));
    } finally {
      trip.done = true;
    }
  }

  /// Airplane mode on with the app in front; [write] after [writeAfter];
  /// off again once [away] has passed since it went on — whatever failed
  /// meanwhile: the device keeps no airplane mode of a test's.
  Future<void> _drop(
    _Trip trip,
    EmulatorDevice emulator, {
    required Duration away,
    required Duration writeAfter,
    required TripWrite? write,
  }) async {
    try {
      // The answer to `POST /drops` first: with the network gone at once
      // the device never heard it ("Software caused connection abort").
      await _wait(dropLead);
      final left = _now();
      trip.add(
        await _step(
          'the network off (airplane mode)',
          emulator.airplaneMode(on: true),
        ),
      );
      await _meanwhile(trip, left, away, writeAfter, write);
    } finally {
      trip
        ..add(await _step('the network back', emulator.airplaneMode(on: false)))
        ..done = true;
    }
  }

  /// The write [writeAfter] in, and the wait until [away] has passed since
  /// [left].
  Future<void> _meanwhile(
    _Trip trip,
    DateTime left,
    Duration away,
    Duration writeAfter,
    TripWrite? write,
  ) async {
    await _wait(writeAfter);
    if (write != null) {
      try {
        final (status, answer) = await _send(write);
        trip.add(
          TripStep(
            step: 'the other device wrote',
            at: _now(),
            ok: status >= 200 && status < 300,
            detail: '$status $answer',
          ),
        );
      } on Object catch (error) {
        trip.add(
          TripStep(
            step: 'the other device wrote',
            at: _now(),
            ok: false,
            detail: '$error',
          ),
        );
      }
    }
    final rest = away - _now().difference(left);
    if (rest > Duration.zero) await _wait(rest);
  }

  Future<TripStep> _step(String step, HostCommand command) async {
    final (executable, arguments) = command;
    final said = '${executable.split('/').last} ${arguments.join(' ')}';
    try {
      final result = await _run(executable, arguments);
      final error = '${result.stderr}'.trim();
      return TripStep(
        step: step,
        at: _now(),
        ok: result.exitCode == 0,
        detail:
            '$said → exit ${result.exitCode}'
            '${error.isEmpty ? '' : ': $error'}',
      );
    } on Object catch (error) {
      return TripStep(step: step, at: _now(), ok: false, detail: '$error');
    }
  }

  static Duration _seconds(
    Object? value,
    String name, {
    required int fallback,
  }) {
    if (value == null) return Duration(seconds: fallback);
    if (value is! num || value <= 0 || value > 120) {
      throw FormatException('$name: seconds, more than 0 and at most 120');
    }
    return Duration(milliseconds: (value * 1000).round());
  }

  static Future<(int, String)> _post(TripWrite write) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(write.url);
      write.headers.forEach(request.headers.set);
      request.write(write.body);
      final response = await request.close();
      return (response.statusCode, await utf8.decodeStream(response));
    } finally {
      client.close();
    }
  }

  static Response _json(int status, Object body) => Response(
    status,
    body: jsonEncode(body),
    headers: {HttpHeaders.contentTypeHeader: 'application/json'},
  );
}

final class _Trip {
  new(this.id);

  final int id;
  final List<TripStep> steps = [];
  bool done = false;

  void add(TripStep step) => steps.add(step);

  Map<String, Object> toJson() => {
    'id': id,
    'done': done,
    'steps': [for (final step in steps) step.toJson()],
  };
}

String? _option(List<String> args, String name) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--$name' && i + 1 < args.length) return args[i + 1];
    if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
  }
  return null;
}
