import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:soak/src/device/device_config.dart';
import 'package:soak/src/device/generic_kinds.dart';
import 'package:soak/src/orchestrator/api.dart';
import 'package:soak/src/orchestrator/backend.dart';
import 'package:soak/src/orchestrator/convergence.dart';
import 'package:soak/src/orchestrator/fleet.dart';
import 'package:soak/src/orchestrator/many_kinds_server.dart';
import 'package:soak/src/orchestrator/options.dart';
import 'package:soak/src/orchestrator/report.dart';

/// Everything one run of the CLI holds: its options, the backend, the user
/// it writes as, the devices, the report, and a clock.
final class RunContext {
  new _({
    required this.options,
    required this.report,
    required this.reportDir,
    required this.dataDir,
    required this.soakPackage,
    required this.user,
    required this.log,
  });

  final SoakOptions options;
  final SoakReport report;
  final String reportDir;
  final String dataDir;
  final String soakPackage;

  /// The user every device of the run signs in as: one user's devices hold
  /// the same rows once everything is synced.
  final String user;

  /// Where the CLI says what it does.
  final void Function(String line) log;

  final clock = Stopwatch();
  DemoBackend? backend;

  /// The many-kinds server (`--backend kinds`), in this process.
  ManyKindsServer? kindsServer;
  late Uri backendUrl;
  late BackendApi api;
  late Fleet fleet;
  Timer? _backendSampler;
  Timer? _loadSampler;
  final List<DeviceLink> devices = [];

  double get seconds => clock.elapsedMicroseconds / 1e6;

  static Future<RunContext> create(
    SoakOptions options, {
    void Function(String line)? log,
  }) async {
    final soakPackage = await packageDirectory();
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '')
        .replaceAll('-', '')
        .split('.')
        .first;
    final reportDir =
        options.report ?? '$soakPackage/build/soak/${options.scenario}-$stamp';
    await Directory(reportDir).create(recursive: true);
    final dataDir = '$reportDir/data';
    await Directory(dataDir).create(recursive: true);
    final run = math.Random()
        .nextInt(1 << 32)
        .toRadixString(16)
        .padLeft(8, '0');
    return RunContext._(
      options: options,
      report: SoakReport(
        scenario: options.scenario,
        parameters: options.asMap,
        startedAt: DateTime.now(),
      ),
      reportDir: Directory(reportDir).absolute.path,
      dataDir: Directory(dataDir).absolute.path,
      soakPackage: soakPackage,
      user: 'soak-$run',
      log: log ?? (line) => stdout.writeln(line),
    );
  }

  /// The soak package's directory: where `flutter test` runs the devices.
  static Future<String> packageDirectory() async {
    final library = await Isolate.resolvePackageUri(
      Uri.parse('package:soak/soak_device.dart'),
    );
    if (library == null) {
      throw StateError('Cannot find package:soak; run from the workspace');
    }
    return File.fromUri(library).parent.parent.path;
  }

  /// Starts the backend (or takes the one named), signs the run's user in,
  /// and opens the devices' control server.
  Future<void> open() async {
    clock.start();
    // The machine is shared: what else ran is part of every time measured.
    _sampleLoad();
    _loadSampler = Timer.periodic(options.sample, (_) => _sampleLoad());
    if (options.backend == 'auto') {
      final backend = this.backend = DemoBackend(
        backendPath: DemoBackend.pathFrom(soakPackage),
      );
      log('Starting the demo backend …');
      await backend.start();
      backendUrl = backend.baseUrl;
      log('Backend on $backendUrl');
      _backendSampler = Timer.periodic(options.sample, (_) async {
        final rss = await backend.rss();
        if (rss != null) report.backendRss.add((seconds, rss.toDouble()));
      });
    } else if (options.backend == 'kinds') {
      final server = kindsServer = await ManyKindsServer.start();
      backendUrl = server.baseUrl;
      log(
        'The demo backend\'s sync API for any kind, in this process, on '
        '$backendUrl',
      );
      _backendSampler = Timer.periodic(options.sample, (_) {
        report.backendRss.add((seconds, ProcessInfo.currentRss.toDouble()));
      });
    } else {
      backendUrl = Uri.parse(options.backend);
    }
    api = BackendApi(base: backendUrl, user: user);
    await api.login();
    fleet = await Fleet.open(soakPackage: soakPackage, logDir: reportDir);
    report.note(seconds, 'backend $backendUrl, user $user');
  }

  /// The configuration of device [index] for [mission]: the run's options,
  /// with [overrides] applied.
  DeviceConfig deviceConfig(
    int index, {
    required String mission,
    List<String>? kinds,
    double? writesPerSecond,
    Duration? editEvery,
    bool noEdits = false,
    Duration? autoSync,
    bool noAutoSync = false,
    String? feed,
    int? pageSize,
    int pushOps = 0,
    int hotEdits = 0,
    int bigRows = 0,
    int bigRowBytes = 0,
    int ballastMegabytes = 0,
    int bigDbSyncs = 0,
    bool? search,
    bool? twoEngines,
    bool? batch,
    bool? coalesce,
    bool? pushOnEnqueue,
    String? name,
  }) {
    final deviceName = name ?? 'D${index + 1}';
    final editing = noEdits ? null : (editEvery ?? options.editEvery);
    final auto = noAutoSync ? null : (autoSync ?? options.autoSync);
    return DeviceConfig(
      index: index,
      name: deviceName,
      mission: mission,
      dbPath: '$dataDir/$deviceName.sqlite',
      backendUrl: '$backendUrl',
      user: user,
      controlUrl: fleet.controlUrl(deviceName),
      kinds: kinds ?? options.kinds,
      writesPerSecond: writesPerSecond ?? options.writesPerSecond,
      editEveryMs: editing?.inMilliseconds,
      deleteEveryMs: options.deleteEvery?.inMilliseconds,
      autoSyncMs: auto?.inMilliseconds,
      feed: feed ?? options.feed,
      pageSize: pageSize ?? options.pageSize,
      coalesce: coalesce ?? options.coalesce,
      batch: batch ?? options.batch,
      batchSize: options.batchSize,
      pushConcurrency: options.pushConcurrency,
      pushOnEnqueue: pushOnEnqueue ?? options.pushOnEnqueue,
      pushMaxWaitMs: options.pushMaxWait?.inMilliseconds,
      sampleEveryMs: options.sample.inMilliseconds,
      heapEveryMs: options.heapEvery.inMilliseconds,
      search: search ?? options.search,
      twoEngines: twoEngines ?? options.twoEngines,
      pushOps: pushOps,
      hotEdits: hotEdits,
      bigRows: bigRows,
      bigRowBytes: bigRowBytes,
      ballastMegabytes: ballastMegabytes,
      bigDbSyncs: bigDbSyncs,
      seed: index + 1,
    );
  }

  /// Starts [configs] one after the other — each `flutter test` runs the
  /// build hooks that put SQLite's library into the package's `build/`,
  /// and two at once break each other's — and returns once every one said
  /// hello.
  Future<List<DeviceLink>> launch(List<DeviceConfig> configs) async {
    log('Starting ${configs.map((c) => c.name).join(', ')} …');
    final launched = <DeviceLink>[];
    for (final config in configs) {
      launched.add(await fleet.launch(config, flutter: options.flutter));
    }
    devices.addAll(launched);
    for (final link in launched) {
      final hello = await link.hello;
      report.note(
        seconds,
        '${link.name} up: pid ${hello['pid']}, '
        '${((hello['rss']! as int) / 1048576).toStringAsFixed(0)} MB',
      );
    }
    return launched;
  }

  /// Runs [configs] in this process — [run] runs one — instead of starting
  /// processes: what the package's tests do.
  Future<List<DeviceLink>> attach(
    List<DeviceConfig> configs,
    Future<void> Function(DeviceConfig config) run,
  ) async {
    final attached = [
      for (final config in configs)
        await fleet.attach(config, () => run(config)),
    ];
    devices.addAll(attached);
    return attached;
  }

  /// A convergence check: every device stops writing and syncs until
  /// nothing is queued, then pulls once more and says what it holds; the
  /// server is read back; they are compared. With [resume] the devices
  /// write again afterwards.
  Future<Convergence> check(
    List<DeviceLink> links, {
    required bool resume,
    List<String>? kinds,
  }) async {
    final at = seconds;
    log('Convergence check at ${(at / 60).toStringAsFixed(1)} min …');
    await Future.wait([
      for (final link in links) link.next('paused', command: {'type': 'pause'}),
    ]);
    final drained = await Future.wait([
      for (final link in links)
        link.next(
          'drained',
          command: {'type': 'drain'},
          timeout: const Duration(minutes: 10),
        ),
    ]);
    final states = await Future.wait([
      for (final link in links)
        link.next(
          'state',
          command: {'type': 'settle'},
          timeout: const Duration(minutes: 10),
        ),
    ]);
    final checked = kinds ?? links.first.config.kinds;
    final server = <String, Holding>{};
    final serverCanonical = <String, Map<String, String>>{};
    for (final name in checked) {
      final kind = soakKind(name);
      final read = await api.canonical(kind);
      serverCanonical[name] = read.live;
      server[name] = Holding.fromCanonical(read.live, deleted: read.deleted);
    }
    final deviceHoldings = <String, Map<String, Holding>>{
      for (final state in states)
        state['name']! as String: {
          for (final MapEntry(:key, :value)
              in (state['kinds']! as Map<String, Object?>).entries)
            if (checked.contains(key))
              key: Holding.fromState(value! as Map<String, Object?>),
        },
    };
    var convergence = Convergence.compare(
      atSeconds: at,
      server: server,
      devices: deviceHoldings,
    );
    if (!convergence.converged) {
      final samples = <String, Map<String, Map<String, String?>>>{};
      for (final kind in convergence.kinds) {
        for (final difference in kind.differences) {
          final ids = [
            ...difference.different.take(3),
            ...difference.missing.take(2),
            ...difference.extra.take(2),
          ];
          if (ids.isEmpty) continue;
          final link = links.firstWhere((l) => l.name == difference.device);
          final rows = await link.next(
            'rows',
            command: {'type': 'rows', 'kind': kind.kind, 'ids': ids},
          );
          final mine = rows['rows']! as Map<String, Object?>;
          samples['${kind.kind} ${difference.device}'] = {
            for (final id in ids)
              id: {
                'server': serverCanonical[kind.kind]![id],
                'device': mine[id] as String?,
              },
          };
        }
      }
      convergence = convergence.withSamples(samples);
    }
    report.convergence.add(convergence);
    report.note(
      seconds,
      'convergence check (started ${(at / 60).toStringAsFixed(1)} min): '
      '${convergence.converged ? 'converged' : 'NOT converged'}; drained in '
      '${[for (final d in drained) '${d['name']} ${d['syncs']} syncs/${d['ms']} ms, ${d['pending']} left'].join(', ')}',
    );
    log(
      '  ${convergence.converged ? 'converged' : 'NOT converged'} '
      '(${[for (final k in convergence.kinds) '${k.kind}: server ${k.server.live}'].join(', ')})',
    );
    if (resume) {
      await Future.wait([
        for (final link in links)
          link.next('resumed', command: {'type': 'resume'}),
      ]);
    }
    return convergence;
  }

  /// The machine's load average over the last minute (`sysctl
  /// vm.loadavg` on macOS, `/proc/loadavg` on Linux), into the report.
  void _sampleLoad() {
    final load = loadAverage();
    if (load != null) report.load.add((seconds, load));
  }

  /// Copies what the devices sent so far into the report: their samples
  /// and results.
  void collect() {
    for (final link in devices) {
      if (link.samples.isNotEmpty) {
        report.deviceSamples[link.name] = link.samples;
      }
      if (link.result case final result?) {
        report.deviceResults[link.name] = result;
      }
    }
    report.took = clock.elapsed;
  }

  /// Stops every device, keeps what they sent, stops the backend (putting
  /// the generated server back) and writes the report — with [judge]'s
  /// verdicts, given what the devices sent last: a device's final sample,
  /// taken once it stopped, carries a heap census of a device at rest.
  Future<void> close({void Function(SoakReport report)? judge}) async {
    _backendSampler?.cancel();
    _loadSampler?.cancel();
    _sampleLoad();
    for (final link in devices) {
      final code = await link.stop();
      if (code != 0) report.note(seconds, '${link.name} exited with $code');
      await link.closeLog();
    }
    collect();
    for (final link in devices) {
      for (final message in link.messages) {
        if (message['type'] == 'bye') {
          report.note(
            seconds,
            '${link.name} bye: timers ${message['timers']}, errors '
            '${message['errors']}',
          );
        }
      }
    }
    judge?.call(report);
    await fleet.close();
    api.close();
    await kindsServer?.close();
    final backend = this.backend;
    if (backend != null) {
      await backend.stop();
      report.extra['backendRestarts'] = backend.restarts;
    }
    report.took = clock.elapsed;
    await report.write(reportDir);
    if (!options.keepData) {
      await Directory(dataDir).delete(recursive: true);
    }
    log('Report: $reportDir/summary.md');
  }
}

/// The machine's load average over the last minute, or null where it cannot
/// be read.
double? loadAverage() {
  try {
    if (Platform.isLinux) {
      final text = File('/proc/loadavg').readAsStringSync();
      return double.tryParse(text.split(' ').first);
    }
    if (Platform.isMacOS) {
      final result = Process.runSync('sysctl', ['-n', 'vm.loadavg']);
      // `{ 3.10 2.83 2.85 }`
      final parts = (result.stdout as String)
          .replaceAll(RegExp(r'[{}]'), ' ')
          .trim()
          .split(RegExp(r'\s+'));
      return double.tryParse(parts.first);
    }
  } on Object {
    return null;
  }
  return null;
}
