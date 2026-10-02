import 'dart:async';
import 'dart:io';

/// The demo's backend (`example/backend`), started for a soak with
/// `dart_frog dev` on a port nobody uses — the docs app's
/// `test/helpers/backend_server.dart`, with the same lock file, and what a
/// soak needs besides: a restart on the same port, the server's process id
/// and its resident memory.
///
/// `dart_frog dev` generates the server into the backend's `.dart_frog`
/// directory before it starts it, and git tracks `.dart_frog/server.dart`:
/// [stop] puts the committed one back ([restoreGeneratedServer]).
final class DemoBackend {
  new({required this.backendPath, this.port});

  /// The backend's directory.
  final String backendPath;

  /// The port to use; a free one when null.
  int? port;

  Process? _process;
  final List<String> _output = [];
  var restarts = 0;

  /// What requests go to.
  Uri get baseUrl => Uri.parse('http://localhost:${port!}');

  /// What the server printed, for a run that has to say why it failed.
  String get output => _output.join();

  /// The backend of the repository the soak package is in.
  static String pathFrom(String soakPackage) =>
      Directory('$soakPackage/../backend').absolute.uri
          .normalizePath()
          .toFilePath();

  /// Starts the server, and returns once `/health` answers. One at a time
  /// on the machine (the lock file of the e2e tests): two `dart_frog dev`
  /// generating into one directory at the same moment break each other.
  Future<void> start() async {
    final lock = await File(
      '${Directory.systemTemp.path}/demo_backend_server.lock',
    ).open(mode: FileMode.write);
    await lock.lock(FileLock.blockingExclusive);
    try {
      port ??= await freePort();
      final vmServicePort = await freePort();
      final process = _process = await Process.start('dart_frog', [
        'dev',
        '--port',
        '$port',
        '--dart-vm-service-port',
        '$vmServicePort',
      ], workingDirectory: backendPath);
      process.stdout.transform(const SystemEncoding().decoder).listen(_keep);
      process.stderr
          .transform(const SystemEncoding().decoder)
          .listen((text) => _keep('[stderr] $text'));
      await _waitUntilReady();
    } finally {
      await lock.unlock();
      await lock.close();
    }
  }

  void _keep(String text) {
    _output.add(text);
    // A server that runs for hours prints for hours: keep the end.
    if (_output.length > 2000) _output.removeRange(0, 1000);
  }

  Future<void> _waitUntilReady() async {
    final start = _output.length;
    for (var i = 0; i < 300; i++) {
      if (_output
          .skip(start)
          .any((line) => line.contains('Hot reload is enabled'))) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      for (var i = 0; i < 100; i++) {
        try {
          final request = await client.getUrl(baseUrl.replace(path: '/health'));
          final response = await request.close();
          await response.drain<void>();
          if (response.statusCode == 200) return;
        } on Object {
          // Not up yet.
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } finally {
      client.close();
    }
    throw StateError(
      'The backend did not start within 40 s. Its output:\n$output',
    );
  }

  /// Stops the server and starts it again on the same port. Everything it
  /// held in memory — every user's records and every token — is gone.
  Future<Duration> restart() async {
    final watch = Stopwatch()..start();
    await stop(restore: false);
    await start();
    restarts++;
    return watch.elapsed;
  }

  /// Stops the server — the `dart_frog` wrapper and the server it started —
  /// and, unless [restore] is false, puts the committed
  /// `.dart_frog/server.dart` back.
  Future<void> stop({bool restore = true}) async {
    final process = _process;
    _process = null;
    if (process != null) {
      process.kill();
      await process.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          process.kill(ProcessSignal.sigkill);
          return -1;
        },
      );
    }
    final port = this.port;
    if (port != null) await killListeners(port);
    if (restore) await restoreGeneratedServer(backendPath);
  }

  /// The id of the process listening on the port: the server itself, not
  /// the `dart_frog` wrapper.
  Future<int?> serverPid() async {
    final port = this.port;
    if (port == null) return null;
    final pids = await listeners(port);
    return pids.isEmpty ? null : pids.first;
  }

  /// The server's resident memory, in bytes (`ps -o rss=`), or null.
  Future<int?> rss() async {
    final pid = await serverPid();
    return pid == null ? null : rssOf(pid);
  }

  /// The resident memory of process [pid] in bytes, or null when it is
  /// gone.
  static Future<int?> rssOf(int pid) async {
    final result = await Process.run('ps', ['-o', 'rss=', '-p', '$pid']);
    final kb = int.tryParse((result.stdout as String).trim());
    return kb == null ? null : kb * 1024;
  }

  /// The processes listening on [port] (`lsof -ti tcp:<port> -sTCP:LISTEN`).
  static Future<List<int>> listeners(int port) async {
    try {
      final result = await Process.run('lsof', [
        '-ti',
        'tcp:$port',
        '-sTCP:LISTEN',
      ]);
      return (result.stdout as String)
          .split(RegExp(r'\s+'))
          .map(int.tryParse)
          .whereType<int>()
          .toList();
    } on ProcessException {
      return const [];
    }
  }

  /// Kills every process listening on [port] — a term first, a kill after
  /// a while — and returns once the port is free. Listening only: a
  /// process with a connection to the port (this one's keep-alive
  /// connections) is not the server.
  static Future<void> killListeners(int port) async {
    for (var attempt = 0; attempt < 30; attempt++) {
      final pids = await listeners(port);
      if (pids.isEmpty) return;
      for (final pid in pids) {
        Process.killPid(
          pid,
          attempt < 10 ? ProcessSignal.sigterm : ProcessSignal.sigkill,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }

  static Future<int> freePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }
}

/// Puts `.dart_frog/server.dart` back the way git has it, byte for byte —
/// `dart_frog dev` regenerates it at every start. Only when the backend is
/// in a git checkout and the file differs; returns whether it wrote it.
Future<bool> restoreGeneratedServer(String backendPath) async {
  final file = File('$backendPath/.dart_frog/server.dart');
  final ProcessResult result;
  try {
    result = await Process.run(
      'git',
      ['show', 'HEAD:./.dart_frog/server.dart'],
      workingDirectory: backendPath,
      stdoutEncoding: null,
    );
  } on ProcessException {
    return false;
  }
  if (result.exitCode != 0) return false;
  final committed = result.stdout as List<int>;
  if (file.existsSync()) {
    final current = file.readAsBytesSync();
    if (_same(current, committed)) return false;
  }
  file.writeAsBytesSync(committed, flush: true);
  return true;
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
