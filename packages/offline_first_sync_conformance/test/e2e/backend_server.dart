import 'dart:async';
import 'dart:io';

/// The demo's backend (`example/backend`), started for an end-to-end test
/// with `dart_frog dev` on a port nobody uses — a copy of the docs app's
/// `test/helpers/backend_server.dart`, with the same lock file, so that the
/// two never generate the backend's server at the same moment.
///
/// `dart_frog dev` generates the server into the backend's `.dart_frog`
/// directory before it starts it: git tracks `.dart_frog/server.dart`, so a
/// run leaves it regenerated.
final class BackendServer {
  new({required this.backendPath});

  /// The backend's directory.
  final String backendPath;

  Process? _process;
  int? _port;
  final List<String> _output = [];

  /// The port the server listens on.
  int get port => _port ?? (throw StateError('Server not started yet'));

  /// What requests go to.
  Uri get baseUrl => Uri.parse('http://localhost:$port');

  /// What the server printed, for a test that has to say why it failed.
  String get output => _output.join();

  /// The backend of the repository [from] is in — this package's directory,
  /// where `dart test` runs, or the repository's root.
  static String pathFrom(String from) {
    final root = from.endsWith('offline_first_sync_conformance')
        ? '$from/../..'
        : from;
    return Directory('$root/example/backend').absolute.uri
        .normalizePath()
        .toFilePath();
  }

  /// Starts the server on a free port, and returns once `/health` answers.
  ///
  /// One at a time: every `dart_frog dev` generates its server into the
  /// backend's `.dart_frog` directory, and two that start at the same moment
  /// break each other's. A lock file outside the project makes the second
  /// wait until the first is up.
  Future<void> start() async {
    final lock = await File(
      '${Directory.systemTemp.path}/demo_backend_server.lock',
    ).open(mode: FileMode.write);
    await lock.lock(FileLock.blockingExclusive);
    try {
      await _start();
    } finally {
      await lock.unlock();
      await lock.close();
    }
  }

  Future<void> _start() async {
    final port = _port = await _freePort();
    final vmServicePort = await _freePort();
    final process = _process = await Process.start('dart_frog', [
      'dev',
      '--port',
      '$port',
      '--dart-vm-service-port',
      '$vmServicePort',
    ], workingDirectory: backendPath);
    process.stdout
        .transform(const SystemEncoding().decoder)
        .listen(_output.add);
    process.stderr
        .transform(const SystemEncoding().decoder)
        .listen((text) => _output.add('[stderr] $text'));
    await _waitUntilReady();
  }

  Future<void> _waitUntilReady() async {
    // The server answers only once hot reload is set up.
    for (var i = 0; i < 150; i++) {
      if (_output.any((line) => line.contains('Hot reload is enabled'))) break;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      for (var i = 0; i < 30; i++) {
        try {
          final request = await client.getUrl(baseUrl.replace(path: '/health'));
          final response = await request.close();
          await response.drain<void>();
          if (response.statusCode == 200) return;
        } on Object {
          // Not up yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } finally {
      client.close();
    }
    throw StateError(
      'The backend did not start within 36 s. Its output:\n$output',
    );
  }

  /// Stops the server — the `dart_frog` wrapper and the server it started.
  ///
  /// `dart_frog` is a shell script that starts the real server as a child:
  /// killing the wrapper alone left the server listening on its port after
  /// every run (seven runs, seven servers). Whatever still holds the port is
  /// killed too, and the port is waited for.
  Future<void> stop() async {
    final process = _process;
    final port = _port;
    if (process == null) return;
    _process = null;
    process.kill();
    await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    if (port != null) await _killListeners(port);
  }

  /// Kills every process listening on [port]
  /// (`lsof -ti tcp:<port> -sTCP:LISTEN`) — a term first, a kill after a
  /// while — and returns once the port is free. Without `lsof` on the
  /// machine there is nothing more to do.
  static Future<void> _killListeners(int port) async {
    for (var attempt = 0; attempt < 15; attempt++) {
      final List<int> pids;
      try {
        // Listening only: without `-sTCP:LISTEN` lsof names every process
        // with a connection to the port too — this test's own, whose
        // keep-alive connections to the server were still open, so the test
        // killed itself in `tearDownAll` and left the server running.
        final result = await Process.run('lsof', [
          '-ti',
          'tcp:$port',
          '-sTCP:LISTEN',
        ]);
        pids = (result.stdout as String)
            .split(RegExp(r'\s+'))
            .map(int.tryParse)
            .whereType<int>()
            .toList();
      } on ProcessException {
        return;
      }
      if (pids.isEmpty) return;
      for (final pid in pids) {
        Process.killPid(
          pid,
          attempt < 5 ? ProcessSignal.sigterm : ProcessSignal.sigkill,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  static Future<int> _freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }
}
