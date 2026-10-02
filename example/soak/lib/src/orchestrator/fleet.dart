import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:soak/src/device/device_config.dart';

/// The devices of a run: a control server the devices connect to, and
/// their processes — each `flutter test --enable-vmservice
/// device/host_test.dart` with its configuration in `SOAK_DEVICE`.
final class Fleet {
  new _(this._server, {required this.soakPackage, required this.logDir}) {
    _server.listen(_accept);
  }

  final HttpServer _server;

  /// The soak package's directory: where `flutter test` runs.
  final String soakPackage;

  /// Where each device's process output is written.
  final String logDir;

  final Map<String, DeviceLink> devices = {};
  final _connected = <String, Completer<DeviceLink>>{};

  static Future<Fleet> open({
    required String soakPackage,
    required String logDir,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return Fleet._(server, soakPackage: soakPackage, logDir: logDir);
  }

  /// Where a device connects: `ws://127.0.0.1:<port>/device/<name>`.
  String controlUrl(String name) =>
      'ws://127.0.0.1:${_server.port}/device/$name';

  Future<void> _accept(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    if (segments.length != 2 || segments.first != 'device') {
      request.response.statusCode = 404;
      await request.response.close();
      return;
    }
    final name = segments[1];
    final socket = await WebSocketTransformer.upgrade(request);
    final link = devices[name];
    if (link == null) {
      await socket.close(4404, 'unknown device');
      return;
    }
    link._attach(socket);
    _connected[name]?.complete(link);
  }

  /// Starts a device and returns once it said hello.
  Future<DeviceLink> launch(
    DeviceConfig config, {
    required String flutter,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    final link = devices[config.name] = DeviceLink(config);
    final connected = _connected[config.name] = Completer<DeviceLink>();
    final command = flutter.split(' ');
    // Closed by the link, once its process is over (`closeLog`).
    // ignore: close_sinks
    final log = File('$logDir/${config.name}.log').openWrite();
    final process = await Process.start(
      command.first,
      [
        ...command.skip(1),
        'test',
        '--no-pub',
        '--enable-vmservice',
        'device/host_test.dart',
      ],
      workingDirectory: soakPackage,
      environment: {DeviceConfig.environmentKey: config.encode()},
    );
    link
      .._process = process
      .._log = log;
    process.stdout.listen(log.add);
    process.stderr.listen(log.add);
    unawaited(
      process.exitCode.then((code) {
        link.exitCode = code;
        if (!connected.isCompleted) {
          connected.completeError(
            StateError(
              'Device ${config.name} exited with $code before it connected; '
              'see ${config.name}.log',
            ),
          );
        }
        if (!link._exited.isCompleted) link._exited.complete(code);
      }),
    );
    await connected.future.timeout(timeout);
    await link.hello.timeout(timeout);
    return link;
  }

  /// A device that runs in this process — [run] runs it — rather than in a
  /// process of its own: for the package's tests, which have no Flutter to
  /// run a device host with (and so no live feed).
  Future<DeviceLink> attach(
    DeviceConfig config,
    Future<void> Function() run, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final link = devices[config.name] = DeviceLink(config);
    final connected = _connected[config.name] = Completer<DeviceLink>();
    unawaited(
      run().then(
        (_) => link._exited.complete(0),
        onError: (Object error) {
          if (!connected.isCompleted) connected.completeError(error);
          link._exited.complete(1);
        },
      ),
    );
    await connected.future.timeout(timeout);
    await link.hello.timeout(timeout);
    return link;
  }

  Future<void> close() async {
    for (final link in devices.values) {
      await link.kill();
    }
    await _server.close(force: true);
  }
}

/// One device as the CLI sees it: what it sent, and a way to send it
/// commands and wait for its answers.
final class DeviceLink {
  new(this.config);

  final DeviceConfig config;
  String get name => config.name;

  WebSocket? _socket;
  Process? _process;
  IOSink? _log;
  int? exitCode;
  int? pid;
  final _exited = Completer<int>();
  final _hello = Completer<Map<String, Object?>>();

  /// Every sample the device sent, in order.
  final List<Map<String, Object?>> samples = [];

  /// Every message of another type, in order.
  final List<Map<String, Object?>> messages = [];

  /// Messages nobody waited for yet, oldest first: a device may answer
  /// before the CLI asks for the answer (`started`, `result`).
  final List<Map<String, Object?>> _backlog = [];
  final List<(String, Completer<Map<String, Object?>>)> _waiting = [];

  /// The device's hello: its process id and starting memory.
  Future<Map<String, Object?>> get hello => _hello.future;

  Future<int> get exited => _exited.future;

  void _attach(WebSocket socket) {
    _socket = socket;
    socket.listen(
      (data) {
        if (data is! String) return;
        final message = jsonDecode(data) as Map<String, Object?>;
        switch (message['type']) {
          case 'hello':
            pid = message['pid'] as int?;
            if (!_hello.isCompleted) _hello.complete(message);
            return;
          case 'sample':
            samples.add(message);
            return;
        }
        messages.add(message);
        final index = _waiting.indexWhere((w) => w.$1 == message['type']);
        if (index >= 0) {
          _waiting.removeAt(index).$2.complete(message);
        } else {
          _backlog.add(message);
        }
        // A mission that failed answers nothing else: whoever waits learns
        // it now rather than at the timeout.
        if (message['type'] == 'result' && message['failed'] != null) {
          for (final (_, waiter) in _waiting) {
            waiter.completeError(
              StateError('$name failed: ${message['failed']}'),
            );
          }
          _waiting.clear();
        }
      },
      onDone: () {},
      onError: (Object _) {},
    );
  }

  void send(Map<String, Object?> command) => _socket?.add(jsonEncode(command));

  /// The next message of [type]. With a [command], what the device answers
  /// to it: an older message of that type is dropped and the command sent.
  /// Without one, the oldest message of that type that nobody took yet, or
  /// the next to come.
  Future<Map<String, Object?>> next(
    String type, {
    Map<String, Object?>? command,
    Duration timeout = const Duration(minutes: 10),
  }) {
    if (command == null) {
      final index = _backlog.indexWhere((m) => m['type'] == type);
      if (index >= 0) return Future.value(_backlog.removeAt(index));
    } else {
      _backlog.removeWhere((m) => m['type'] == type);
    }
    if (result case final result? when result['failed'] != null) {
      return Future.error(StateError('$name failed: ${result['failed']}'));
    }
    final waiter = Completer<Map<String, Object?>>();
    _waiting.add((type, waiter));
    if (command != null) send(command);
    return waiter.future.timeout(
      timeout,
      onTimeout: () {
        _waiting.removeWhere((w) => identical(w.$2, waiter));
        throw TimeoutException('$name did not answer $type', timeout);
      },
    );
  }

  /// The mission's result, when it has one.
  Map<String, Object?>? get result {
    for (final message in messages.reversed) {
      if (message['type'] == 'result') return message;
    }
    return null;
  }

  /// Asks the device to stop and waits for its process to end; kills it
  /// (and the processes it started) when it does not within [grace].
  Future<int> stop({Duration grace = const Duration(seconds: 60)}) async {
    send({'type': 'stop', 'reason': 'the run is over'});
    try {
      return await exited.timeout(grace);
    } on TimeoutException {
      await kill();
      return -1;
    }
  }

  /// Kills the device's processes: the `flutter test` it was started as,
  /// the tool it runs and the tester the device lives in.
  Future<void> kill() async {
    final process = _process;
    if (process == null || _exited.isCompleted) {
      await _log?.flush();
      return;
    }
    for (final child in await descendants(process.pid)) {
      Process.killPid(child, ProcessSignal.sigkill);
    }
    process.kill(ProcessSignal.sigkill);
    await exited.timeout(const Duration(seconds: 10), onTimeout: () => -1);
    await _log?.flush();
  }

  Future<void> closeLog() async {
    await _log?.flush();
    await _log?.close();
    _log = null;
  }
}

/// Every process below [pid] (`pgrep -P`, recursively).
Future<List<int>> descendants(int pid) async {
  final result = await Process.run('pgrep', ['-P', '$pid']);
  final children = (result.stdout as String)
      .split(RegExp(r'\s+'))
      .map(int.tryParse)
      .whereType<int>()
      .toList();
  return [
    for (final child in children) ...[child, ...await descendants(child)],
  ];
}
