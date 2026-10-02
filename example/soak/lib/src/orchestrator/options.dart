import 'dart:io';

import 'package:args/args.dart';

/// The scenarios the CLI runs; the first word of its command line, `soak`
/// when there is none.
const scenarios = {
  'soak':
      'N devices writing, editing and syncing for M minutes, with the '
      'live feed, fault windows and convergence checks',
  'pull':
      'R rows on the server, pulled by a fresh device; indexed; pulled '
      'again by a full resync, and by one that clears the tables',
  'push':
      'R operations queued offline, then one sync (coalesce, batch, a '
      'hot row with --hot-edits)',
  'big-rows':
      '--big-rows notes of --bytes each, pushed by one device and '
      'pulled (and indexed) by another',
  'pages':
      'R small rows pulled by one device in pages of --page-size and by '
      'another in pages of --small-page-size',
  'wakes':
      'two devices: one writes at --rate, the other only listens to the '
      'feed — how many wakes, how many runs, how far behind',
  'storm':
      'N devices writing while the backend restarts every '
      '--restart-every for M minutes',
  'big-db':
      'a device whose database holds --db-megabytes of rows, doing '
      'ordinary syncs',
  'day':
      '24 hours and more on a fake clock: auto-sync, backoff, '
      'Retry-After, token expiry, weekly full resyncs (no backend)',
};

/// The command line, parsed, with every default a CI smoke can run in
/// under two minutes.
final class SoakOptions {
  new _(this.scenario, this._args);

  final String scenario;
  final ArgResults _args;

  static ArgParser parser() => ArgParser()
    ..addOption('devices', defaultsTo: '2', help: 'Devices, each a process')
    ..addOption(
      'kinds',
      defaultsTo: '1',
      help:
          'How many of the demo kinds the devices sync (todos, notes, tags, '
          'labels, readings), or a list of them',
    )
    ..addOption('minutes', defaultsTo: '1', help: 'How long the run lasts')
    ..addOption(
      'rate',
      defaultsTo: '1/s',
      help: 'Rows each device writes: 1/s, 20/s, 30/m',
    )
    ..addOption('edit-every', defaultsTo: '5s', help: 'An edit, or off')
    ..addOption('delete-every', defaultsTo: 'off', help: 'A delete, or off')
    ..addOption('auto-sync', defaultsTo: '5s', help: 'startAuto, or off')
    ..addOption(
      'feed',
      defaultsTo: 'ws',
      allowed: ['ws', 'socketio', 'none'],
      help: 'The live feed',
    )
    ..addOption(
      'backend',
      defaultsTo: 'auto',
      help:
          'auto: the demo backend on a free port; kinds: its sync API for '
          'any kind, in this process (pull --pull-kinds over 5); or a URL',
    )
    ..addOption('report', help: 'Where report.json and summary.md go')
    ..addOption('sample', defaultsTo: '5s', help: 'How often devices sample')
    ..addOption('heap-every', defaultsTo: '60s', help: 'The heap census')
    ..addOption(
      'check-every',
      defaultsTo: 'off',
      help: 'Convergence checks during the run (one at the end always)',
    )
    ..addOption(
      'faults',
      defaultsTo: 'off',
      help:
          'EVERY:LENGTH, e.g. 15m:60s — a /simulate/delay and a '
          '/simulate/fail_writes window',
    )
    ..addOption(
      'rows',
      defaultsTo: '1000',
      help:
          'pull, push, pages: rows; soak: when given, rows of each kind '
          'seeded on the server before the devices start',
    )
    ..addOption('page-size', defaultsTo: '500', help: 'SyncConfig.pageSize')
    ..addOption('small-page-size', defaultsTo: '100', help: 'pages: the other')
    ..addOption('pull-kinds', defaultsTo: '1', help: 'pull: kinds × --rows')
    ..addFlag('coalesce', defaultsTo: true, help: 'SyncWriter(coalesce:)')
    ..addFlag('batch', help: 'RestTransport(enableBatch:)')
    ..addOption('batch-size', defaultsTo: '100')
    ..addOption('push-concurrency', defaultsTo: '1')
    ..addFlag('push-on-enqueue', help: 'SyncConfig.pushOnEnqueue')
    ..addOption(
      'push-max-wait',
      defaultsTo: 'off',
      help: 'SyncConfig.enqueuePushMaxWait (wakes: the writer\'s)',
    )
    ..addOption('hot-edits', defaultsTo: '0', help: 'push: edits of one row')
    ..addFlag('search', help: 'pull, big-rows: the search engine over them')
    ..addOption('big-rows', defaultsTo: '5', help: 'big-rows: notes')
    ..addOption('bytes', defaultsTo: '5242880', help: 'big-rows: body size')
    ..addOption('db-megabytes', defaultsTo: '64', help: 'big-db: its size')
    ..addOption('big-db-syncs', defaultsTo: '5', help: 'big-db: syncs timed')
    ..addOption('restart-every', defaultsTo: '30s', help: 'storm')
    ..addFlag('reseed', defaultsTo: true, help: 'storm: put rows back')
    ..addFlag('two-engines', help: 'soak: readings on an engine of their own')
    ..addOption('days', defaultsTo: '8', help: 'day: fake days to drive')
    ..addOption(
      'flutter',
      help: 'How to run flutter (default: "fvm flutter" when fvm is there)',
    )
    ..addFlag('keep-data', help: 'Keep the devices\' database files')
    ..addFlag('help', abbr: 'h', negatable: false);

  static SoakOptions parse(List<String> arguments) {
    final parser = SoakOptions.parser();
    final scenario = arguments.isNotEmpty && !arguments.first.startsWith('-')
        ? arguments.first
        : 'soak';
    if (!scenarios.containsKey(scenario)) {
      throw FormatException(
        'Unknown scenario "$scenario": one of ${scenarios.keys.join(', ')}',
      );
    }
    final rest = arguments.isNotEmpty && !arguments.first.startsWith('-')
        ? arguments.sublist(1)
        : arguments;
    return SoakOptions._(scenario, parser.parse(rest)).._validate();
  }

  /// Reads every option once, so that one the run cannot use fails before
  /// anything is started.
  void _validate() {
    [
      devices,
      rows,
      pageSize,
      smallPageSize,
      pullKinds,
      batchSize,
      pushConcurrency,
      hotEdits,
      bigRows,
      bytes,
      dbMegabytes,
      bigDbSyncs,
      days,
      minutes,
      kinds,
      writesPerSecond,
      sample,
      heapEvery,
      editEvery,
      deleteEvery,
      autoSync,
      checkEvery,
      restartEvery,
      faults,
    ];
  }

  bool get help => _args['help'] as bool;

  int _int(String name) {
    final value = int.tryParse(_args[name] as String);
    if (value == null || value < 0) {
      throw FormatException('--$name must be a whole number');
    }
    return value;
  }

  int get devices => _int('devices');
  int get rows => _int('rows');

  /// Whether `--rows` was given rather than left at its default.
  bool get rowsGiven => _args.wasParsed('rows');
  int get pageSize => _int('page-size');
  int get smallPageSize => _int('small-page-size');
  int get pullKinds => _int('pull-kinds');
  int get batchSize => _int('batch-size');
  int get pushConcurrency => _int('push-concurrency');
  int get hotEdits => _int('hot-edits');
  int get bigRows => _int('big-rows');
  int get bytes => _int('bytes');
  int get dbMegabytes => _int('db-megabytes');
  int get bigDbSyncs => _int('big-db-syncs');
  int get days => _int('days');
  bool get coalesce => _args['coalesce'] as bool;
  bool get batch => _args['batch'] as bool;
  bool get pushOnEnqueue => _args['push-on-enqueue'] as bool;
  bool get search => _args['search'] as bool;
  bool get reseed => _args['reseed'] as bool;
  bool get twoEngines => _args['two-engines'] as bool;
  bool get keepData => _args['keep-data'] as bool;
  String get feed => _args['feed'] as String;
  String get backend => _args['backend'] as String;

  Duration get minutes {
    final value = double.tryParse(_args['minutes'] as String);
    if (value == null || value <= 0) {
      throw const FormatException('--minutes must be a positive number');
    }
    return Duration(milliseconds: (value * 60000).round());
  }

  /// The kinds the devices sync.
  List<String> get kinds {
    const all = ['todos', 'notes', 'tags', 'labels', 'readings'];
    final value = _args['kinds'] as String;
    final count = int.tryParse(value);
    if (count != null) {
      if (count < 1 || count > all.length) {
        throw FormatException('--kinds must be 1 to ${all.length}');
      }
      return all.take(count).toList();
    }
    final named = value.split(',').map((k) => k.trim()).toList();
    for (final kind in named) {
      if (!all.contains(kind)) {
        throw FormatException('--kinds: unknown kind "$kind"');
      }
    }
    return named;
  }

  /// Rows per second each device writes.
  double get writesPerSecond {
    final value = _args['rate'] as String;
    final match = RegExp(r'^(\d+(?:\.\d+)?)\s*/\s*(s|m|h)$').firstMatch(value);
    if (match == null) {
      throw const FormatException('--rate is like 1/s, 20/s or 30/m');
    }
    final n = double.parse(match[1]!);
    return switch (match[2]) {
      's' => n,
      'm' => n / 60,
      _ => n / 3600,
    };
  }

  Duration? duration(String name) => parseDuration(_args[name] as String);

  Duration get sample => duration('sample') ?? const Duration(seconds: 5);
  Duration get heapEvery =>
      duration('heap-every') ?? const Duration(minutes: 1);
  Duration? get editEvery => duration('edit-every');
  Duration? get deleteEvery => duration('delete-every');
  Duration? get autoSync => duration('auto-sync');
  Duration? get checkEvery => duration('check-every');
  Duration? get pushMaxWait => duration('push-max-wait');
  Duration get restartEvery =>
      duration('restart-every') ?? const Duration(seconds: 30);

  /// `(every, length)` of the fault windows, or null.
  (Duration, Duration)? get faults {
    final value = _args['faults'] as String;
    if (value == 'off') return null;
    final parts = value.split(':');
    final every = parts.length == 2 ? parseDuration(parts[0]) : null;
    final length = parts.length == 2 ? parseDuration(parts[1]) : null;
    if (every == null || length == null) {
      throw const FormatException('--faults is like 15m:60s, or off');
    }
    return (every, length);
  }

  String? get report => _args['report'] as String?;

  /// How to run Flutter: `--flutter`, or `fvm flutter` when fvm is on the
  /// PATH, or `flutter`.
  String get flutter {
    final given = _args['flutter'] as String?;
    if (given != null) return given;
    final fvm = Process.runSync('which', ['fvm']);
    return fvm.exitCode == 0 ? 'fvm flutter' : 'flutter';
  }

  /// Every option as given, for the report.
  Map<String, Object?> get asMap => {
    for (final name in _args.options)
      if (name != 'help' && name != 'flutter') name: _args[name],
  };
}

/// `500ms`, `5s`, `15m`, `2h`, `1m30s` as a duration; `off` (or `0`) as
/// null.
Duration? parseDuration(String value) {
  if (value == 'off' || value == '0') return null;
  final part = RegExp(r'(\d+(?:\.\d+)?)(ms|s|m|h)');
  final parts = part.allMatches(value).toList();
  if (parts.isEmpty || parts.map((m) => m[0]).join() != value) {
    throw FormatException(
      '"$value" is not a duration like 500ms, 5s, 15m, 2h or 1m30s',
    );
  }
  var ms = 0.0;
  for (final match in parts) {
    final n = double.parse(match[1]!);
    ms += switch (match[2]) {
      'ms' => n,
      's' => n * 1000,
      'm' => n * 60000,
      _ => n * 3600000,
    };
  }
  return Duration(milliseconds: ms.round());
}
