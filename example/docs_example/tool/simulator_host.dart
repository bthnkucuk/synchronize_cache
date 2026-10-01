/// The Mac's side of the device tests (`integration_test/`) on an iOS
/// simulator: what a test running inside the app cannot do from there —
/// put another app in front of it and bring it back, with the Lab's other
/// device writing on the backend while it is away.
///
/// A trip is `xcrun simctl openurl <udid> https://example.com` (Safari comes
/// to the front: the app goes to the background for real —
/// `applicationDidEnterBackground` and friends), then, a moment later, the
/// request the test handed over (the other device's write), and at the end
/// `xcrun simctl launch <udid> <bundle id>`, which brings the app back. The
/// app's process may be suspended meanwhile, so the write cannot come from
/// the app; it comes from here.
///
/// ```sh
/// fvm dart run tool/simulator_host.dart --udid <udid>   # prints its URL
/// fvm flutter test integration_test -d <udid> \
///   --dart-define=SIMULATOR_HOST=http://localhost:<port>
/// ```
///
/// With `--screenshots <dir>`, `POST /screenshots` `{"name": "05_todos"}`
/// takes one (`xcrun simctl io <udid> screenshot <dir>/05_todos.png`) and
/// answers once it is written: a test asks for it when the screen shows
/// what it should.
///
/// `POST /trips` `{"away": 8, "writeAfter": 2, "write": {"url": …,
/// "headers": {…}, "body": "…"}}` answers `201 {"id": 1}` at once and makes
/// the trip; `GET /trips/1` says how it went, step by step, each with the
/// time it happened (milliseconds since the epoch — the simulator's clock is
/// the Mac's). The write may go to this machine only (`localhost`,
/// `127.0.0.1`): it is the demo backend's, not anybody's.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main(List<String> args) async {
  final udid = _option(args, 'udid');
  if (udid == null || udid.isEmpty) {
    stderr.writeln(
      'Which simulator? --udid <udid> (xcrun simctl list devices booted)',
    );
    exitCode = 64;
    return;
  }
  final host = SimulatorHost(
    udid: udid,
    bundleId: _option(args, 'bundle') ?? SimulatorHost.defaultBundleId,
    screenshots: _option(args, 'screenshots'),
  );
  final server = await shelf_io.serve(
    host.handler,
    InternetAddress.loopbackIPv4,
    int.parse(_option(args, 'port') ?? '0'),
  );
  final url = 'http://localhost:${server.port}';
  final urlFile = _option(args, 'url-file');
  if (urlFile != null) File(urlFile).writeAsStringSync(url);
  stdout.writeln('Simulator host for $udid on $url');
}

/// Runs a command on the Mac: `xcrun simctl …`.
typedef RunCommand = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// Sends the other device's write: its status and body.
typedef SendWrite = Future<(int, String)> Function(TripWrite write);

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
  factory fromJson(Object? json) {
    if (json is! Map<String, Object?>) {
      throw const FormatException('write: an object');
    }
    final url = Uri.tryParse(json['url'] as String? ?? '');
    if (url == null || !const {'localhost', '127.0.0.1'}.contains(url.host)) {
      throw const FormatException(
        'write.url: an address on this machine (localhost, 127.0.0.1)',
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

/// The trips of one simulator, served over HTTP ([handler]).
final class SimulatorHost {
  /// [run] runs `xcrun`, [send] the write, [wait] the pauses — the real
  /// ones unless a test hands in its own.
  new({
    required this.udid,
    this.bundleId = defaultBundleId,
    this.screenshots,
    RunCommand? run,
    SendWrite? send,
    Future<void> Function(Duration)? wait,
    DateTime Function()? clock,
  }) : _run = run ?? Process.run,
       _send = send ?? _post,
       _wait = wait ?? Future<void>.delayed,
       _now = clock ?? DateTime.now;

  /// The app of `ios/Runner`: `PRODUCT_BUNDLE_IDENTIFIER`.
  static const defaultBundleId = 'com.offlinefirstsync.docsExample';

  /// What comes to the front while the app is away: Safari, which opens
  /// https URLs.
  static const otherApp = 'https://example.com';

  final String udid;
  final String bundleId;

  /// Where `POST /screenshots` writes; `null` refuses them.
  final String? screenshots;

  final RunCommand _run;
  final SendWrite _send;
  final Future<void> Function(Duration) _wait;
  final DateTime Function() _now;

  final Map<int, _Trip> _trips = {};
  int _lastId = 0;

  /// `POST /trips`, `GET /trips/<id>`, and `GET /` — which simulator this
  /// is about.
  Handler get handler => (request) async {
    final segments = request.url.pathSegments;
    if (segments.isEmpty && request.method == 'GET') {
      return _json(200, {'udid': udid, 'bundleId': bundleId});
    }
    if (segments.length == 1 &&
        segments.single == 'trips' &&
        request.method == 'POST') {
      return _start(await request.readAsString());
    }
    if (segments.length == 1 &&
        segments.single == 'screenshots' &&
        request.method == 'POST') {
      return _screenshot(await request.readAsString());
    }
    if (segments.length == 2 &&
        segments.first == 'trips' &&
        request.method == 'GET') {
      final trip = _trips[int.tryParse(segments.last)];
      if (trip == null) return _json(404, {'error': 'No such trip'});
      return _json(200, trip.toJson());
    }
    return _json(404, {
      'error': 'POST /trips, GET /trips/<id>, POST /screenshots',
    });
  };

  static final _shotName = RegExp(r'^[0-9a-z][0-9a-z_-]{0,59}$');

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
    final result = await _run('xcrun', [
      'simctl',
      'io',
      udid,
      'screenshot',
      path,
    ]);
    return result.exitCode == 0
        ? _json(201, {'path': path})
        : _json(502, {'error': '${result.stderr}'.trim()});
  }

  Response _start(String body) {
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
      write = json['write'] == null ? null : TripWrite.fromJson(json['write']);
    } on FormatException catch (error) {
      return _json(400, {'error': error.message});
    }
    final trip = _trips[++_lastId] = _Trip(_lastId);
    unawaited(_make(trip, away: away, writeAfter: writeAfter, write: write));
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
      await _simctl(trip, 'another app in front', ['openurl', udid, otherApp]);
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
      await _simctl(trip, 'the app back in front', ['launch', udid, bundleId]);
    } finally {
      trip.done = true;
    }
  }

  Future<void> _simctl(_Trip trip, String step, List<String> args) async {
    try {
      final result = await _run('xcrun', ['simctl', ...args]);
      trip.add(
        TripStep(
          step: step,
          at: _now(),
          ok: result.exitCode == 0,
          detail:
              'xcrun simctl ${args.join(' ')} → exit ${result.exitCode}'
              '${'${result.stderr}'.trim().isEmpty ? '' : ': ${'${result.stderr}'.trim()}'}',
        ),
      );
    } on Object catch (error) {
      trip.add(TripStep(step: step, at: _now(), ok: false, detail: '$error'));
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
