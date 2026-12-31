import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:search_engine/search_engine.dart';
import 'package:soak/src/device/control.dart';
import 'package:soak/src/device/device_config.dart';
import 'package:soak/src/device/device_database.dart';
import 'package:soak/src/device/feed.dart';
import 'package:soak/src/device/generic_kinds.dart';
import 'package:soak/src/device/heap_census.dart';
import 'package:soak/src/device/kinds.dart';
import 'package:soak/src/device/metered_client.dart';
import 'package:soak/src/device/timer_census.dart';

/// One headless device: a database file of its own, a `SyncEngine` with a
/// `RestTransport` on the demo backend, the live feed its host hands in,
/// and a [DeviceConfig.mission] — run until it is over or the CLI says stop.
///
/// Everything it does is measured and sent to the CLI: samples every
/// [DeviceConfig.sampleEvery] (memory, the database file, the outbox, the
/// timers alive, what went over the wire, the runs and their latencies,
/// events and errors by kind, the feed), the heap census every
/// [DeviceConfig.heapEvery], and the mission's result.
final class SoakDevice {
  new({required this.config, this.feedFactory, void Function(String line)? log})
    : _log = log ?? stdout.writeln;

  final DeviceConfig config;
  final FeedFactory? feedFactory;

  /// Where the device's log lines go: its process's output, which the CLI
  /// keeps as `<device>.log`.
  final void Function(String line) _log;

  final census = TimerCensus();
  final _clock = Stopwatch();
  late final math.Random _random = math.Random(config.seed * 7919 + 17);

  late final ControlLink _control;
  late final DeviceDatabase db;
  late final MeteredClient _client;
  MeteredClient? _readingsClient;
  late final SyncEngine<DeviceDatabase> engine;
  SyncEngine<DeviceDatabase>? _readingsEngine;
  late final SyncWriter<DeviceDatabase> _writer;
  SoakFeed? _feed;
  HeapCensus? _heap;
  SearchEngine<DeviceDatabase>? _search;

  String? _token;
  Future<String>? _renewing;
  int renewals = 0;

  final _events = <String, int>{};
  final _errors = <String, int>{};
  final _writes = <String, int>{};
  final _runLatencies = <String, List<int>>{};
  var _runsStarted = 0;
  var _runsCompleted = 0;
  var _runsFailed = 0;
  String? _lastError;
  var _rssMax = 0;

  Timer? _sampler;
  Timer? _rssWatch;
  var _sampling = false;
  DateTime _lastHeap = DateTime.fromMillisecondsSinceEpoch(0);
  final _stopped = Completer<String>();
  StreamSubscription<Map<String, Object?>>? _commands;

  final _watches = <StreamSubscription<Object?>>[];

  Timer? _writeTimer;
  Timer? _editTimer;
  Timer? _deleteTimer;
  var _writing = false;
  var _editing = false;
  var _created = 0;
  var _edited = 0;

  late final List<SoakKind<DataClass>> _kinds = [
    for (final name in config.kinds)
      if (name == 'notes' && config.bigRowBytes > 0)
        NoteKind(bodyBytes: config.bigRowBytes)
      else if (GenericKind.names(name))
        GenericKind(name)
      else
        allKinds[name] ?? (throw ArgumentError.value(name, 'kinds')),
  ];

  /// The kinds the main engine syncs: all of them, but the readings when a
  /// second engine sends those.
  List<SoakKind<DataClass>> get _mainKinds => [
    for (final kind in _kinds)
      if (!(config.twoEngines && kind.kind == 'readings')) kind,
  ];

  double get _seconds => _clock.elapsedMicroseconds / 1e6;

  /// A line in the device's log (the `flutter test` output the CLI keeps).
  void _say(String line) =>
      _log('[soak ${config.name} ${_seconds.toStringAsFixed(1)} s] $line');

  /// Runs the device to its end. Errors nobody awaited — of the packages,
  /// or of the device — are counted (`uncaught:<type>`), not fatal: a soak
  /// reports them.
  Future<void> run() {
    final done = Completer<void>();
    runZonedGuarded(
      () async {
        try {
          await _main();
          if (!done.isCompleted) done.complete();
        } on Object catch (error, stackTrace) {
          if (!done.isCompleted) done.completeError(error, stackTrace);
        }
      },
      (error, stackTrace) {
        _count(_errors, 'uncaught:${error.runtimeType}');
        _lastError = '$error\n$stackTrace'.split('\n').take(12).join('\n');
        _say('uncaught: $_lastError');
      },
      zoneSpecification: census.specification,
    );
    return done.future;
  }

  Future<void> _main() async {
    _clock.start();
    _control = await ControlLink.connect(Uri.parse(config.controlUrl));
    _commands = _control.commands.listen(_onCommand);
    _control.send({
      'type': 'hello',
      'index': config.index,
      'name': config.name,
      'pid': pid,
      'rss': ProcessInfo.currentRss,
    });
    try {
      _heap = await HeapCensus.open();
    } on Object {
      _heap = null;
    }

    _say('control connected; heap census ${_heap == null ? 'off' : 'on'}');
    db = DeviceDatabase.file(config.dbPath);
    await db.customSelect('SELECT 1').get();
    for (final kind in _kinds.whereType<GenericKind>()) {
      await kind.createTable(db);
    }
    _say('database open: ${config.dbPath}');
    _writer = db.syncWriter(coalesce: config.coalesce);
    _client = MeteredClient(device: config.name);
    _token = await _login();
    _say('signed in as ${config.user} on ${config.backendUrl}');
    engine = _buildEngine(
      tables: [for (final kind in _mainKinds) kind.syncTable(db)],
      client: _client,
      batch: config.batch,
    );
    _listen(engine);
    if (config.twoEngines) {
      final readingsClient = _readingsClient = MeteredClient(
        device: config.name,
      );
      final readings = _readingsEngine = _buildEngine(
        tables: [const ReadingKind().syncTable(db)],
        client: readingsClient,
        batch: true,
        clientWins: true,
      );
      _listen(readings);
    }

    _sampler = Timer.periodic(config.sampleEvery, (_) => unawaited(_sample()));
    _rssWatch = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final rss = ProcessInfo.currentRss;
      if (rss > _rssMax) _rssMax = rss;
    });

    Map<String, Object?> result;
    try {
      result = switch (config.mission) {
        'soak' => await _soak(),
        'pull' => await _pull(),
        'push' => await _push(),
        'bigRows' => await _bigRows(),
        'bigDb' => await _bigDb(),
        final other => throw ArgumentError.value(other, 'mission'),
      };
    } on Object catch (error, stackTrace) {
      result = {
        'failed': '$error',
        'stack': '$stackTrace'.split('\n').take(12).join('\n'),
      };
      _say('the mission failed: $error\n$stackTrace');
    }
    _say('mission ${config.mission} over');
    await _sample(force: true);
    _control.send({'type': 'result', 'name': config.name, ...result});
    // A mission other than the soak is over once it reported; the soak
    // was stopped already.
    if (config.mission != 'soak') {
      await _stopped.future.timeout(
        const Duration(minutes: 5),
        onTimeout: () => 'no stop',
      );
    }
    await _shutdown();
  }

  // ---------------------------------------------------------------------------
  // The engines
  // ---------------------------------------------------------------------------

  SyncEngine<DeviceDatabase> _buildEngine({
    required List<SyncableTable<dynamic>> tables,
    required MeteredClient client,
    required bool batch,
    bool clientWins = false,
  }) => SyncEngine<DeviceDatabase>(
    db: db,
    transport: RestTransport(
      base: Uri.parse(config.backendUrl),
      token: () async => 'Bearer ${await _currentToken()}',
      refreshToken: () async => 'Bearer ${await renewToken()}',
      client: client,
      enableBatch: batch,
      batchSize: config.batchSize,
      pushConcurrency: config.pushConcurrency,
      maxRetries: config.maxRetries,
      requestTimeout: config.requestTimeout,
    ),
    tables: tables,
    config: SyncConfig(
      pageSize: config.pageSize,
      pushOnEnqueue: config.pushOnEnqueue,
      enqueuePushMaxWait: config.pushMaxWaitMs == null
          ? null
          : Duration(milliseconds: config.pushMaxWaitMs!),
      conflictStrategy: clientWins
          ? ConflictStrategy.clientWins
          : ConflictStrategy.autoPreserve,
      stampFields: const {'device_id'},
    ),
  );

  void _listen(SyncEngine<DeviceDatabase> engine) {
    engine.events.listen((event) {
      _count(_events, event.runtimeType.toString());
      switch (event) {
        case SyncRunStarted():
          _runsStarted++;
        case SyncCompleted(:final took, :final trigger):
          _runsCompleted++;
          (_runLatencies[trigger?.name ?? 'unknown'] ??= []).add(
            took.inMilliseconds,
          );
        case SyncErrorEvent(:final phase, :final errorInfo, :final runId):
          if (runId != null) _runsFailed++;
          final code = errorInfo.statusCode;
          _count(
            _errors,
            'sync:${phase.name}:${errorInfo.category.name}'
            '${code == null ? '' : ':$code'}',
          );
          _lastError = '${event.error}';
        case OperationFailedEvent(:final errorInfo):
          final code = errorInfo.statusCode;
          _count(
            _errors,
            'op:${errorInfo.category.name}${code == null ? '' : ':$code'}',
          );
        default:
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Signing in
  // ---------------------------------------------------------------------------

  Future<String> _currentToken() async => _token ??= await renewToken();

  /// Signs in again — once for every caller that asks at the same time —
  /// unless [rejected] is not the token any more (somebody renewed it
  /// already).
  Future<String> renewToken({String? rejected}) {
    final current = _token;
    if (rejected != null && current != null && rejected != current) {
      return Future.value(current);
    }
    return _renewing ??= () async {
      try {
        final token = await _login();
        _token = token;
        renewals++;
        return token;
      } finally {
        _renewing = null;
      }
    }();
  }

  Future<String> _login() async {
    final response = await _client.post(
      Uri.parse(config.backendUrl).replace(path: '/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'user': config.user}),
    );
    if (response.statusCode != 200) {
      throw http.ClientException(
        'Sign-in refused: ${response.statusCode} ${response.body}',
      );
    }
    return (jsonDecode(response.body) as Map<String, Object?>)['token']!
        as String;
  }

  // ---------------------------------------------------------------------------
  // Commands from the CLI
  // ---------------------------------------------------------------------------

  void _onCommand(Map<String, Object?> command) {
    switch (command['type']) {
      case 'stop':
        if (!_stopped.isCompleted) {
          _stopped.complete('${command['reason'] ?? 'asked'}');
        }
      case 'pause':
        _pauseWrites();
        _control.send({'type': 'paused', 'name': config.name});
      case 'resume':
        _startWrites();
        _control.send({'type': 'resumed', 'name': config.name});
      case 'drain':
        unawaited(_drain());
      case 'settle':
        unawaited(_settle());
      case 'rows':
        unawaited(_rows(command));
      case 'fullResync':
        unawaited(_fullResync(command['clearData'] == true));
      case 'sample':
        unawaited(_sample(force: true, withHeap: false));
    }
  }

  // ---------------------------------------------------------------------------
  // The soak
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _soak() async {
    // What an app's screen watches for as long as it shows: the count of
    // what waits to be sent (a badge) and the outbox's entries (a sync
    // panel). Their emissions are counted; their subscriptions live as long
    // as the device, as a screen's would.
    _watches.add(
      engine.watchPendingPushCount().listen(
        (_) => _count(_events, 'watch:pendingCount'),
      ),
    );
    _watches.add(
      engine.watchOutboxEntries().listen(
        (_) => _count(_events, 'watch:outboxEntries'),
      ),
    );
    final autoSync = config.autoSync;
    if (autoSync != null) {
      engine.startAuto(interval: autoSync);
      _readingsEngine?.startAuto(interval: autoSync);
    }
    final factory = feedFactory;
    if (config.feed != 'none' && factory != null) {
      final feed = _feed = factory(
        FeedContext(
          config: config,
          engine: engine,
          token: _currentToken,
          renewToken: renewToken,
          onError: (kind) => _count(_errors, 'feed:$kind'),
        ),
      );
      await feed.start();
    }
    // A first sync before the writes start: the full resync of a new
    // database, as an app's first start makes it.
    try {
      await engine.sync();
      await _readingsEngine?.sync();
      _say('first sync done');
    } on Object catch (error) {
      _count(_errors, 'first-sync:${error.runtimeType}');
      _say('first sync failed: $error');
    }
    _startWrites();
    _control.send({'type': 'started', 'name': config.name});
    final reason = await _stopped.future;
    _pauseWrites();
    return {'stopped': reason, 'created': _created, 'edited': _edited};
  }

  void _startWrites() {
    _pauseWrites();
    if (config.writesPerSecond > 0) {
      final every = Duration(
        microseconds: (1e6 / config.writesPerSecond).round(),
      );
      _writeTimer = Timer.periodic(every, (_) => unawaited(_writeOne()));
    }
    final editEvery = config.editEvery;
    if (editEvery != null) {
      _editTimer = Timer.periodic(editEvery, (_) => unawaited(_editOne()));
    }
    final deleteEvery = config.deleteEvery;
    if (deleteEvery != null) {
      _deleteTimer = Timer.periodic(
        deleteEvery,
        (_) => unawaited(_deleteOne()),
      );
    }
  }

  void _pauseWrites() {
    _writeTimer?.cancel();
    _editTimer?.cancel();
    _deleteTimer?.cancel();
    _writeTimer = _editTimer = _deleteTimer = null;
  }

  String _newId(int n) =>
      '${config.name}-${n.toString().padLeft(7, '0')}-'
      '${_random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')}';

  Future<void> _writeOne() async {
    if (_writing) {
      _count(_writes, 'skipped');
      return;
    }
    _writing = true;
    final n = _created++;
    final kind = _kinds[n % _kinds.length];
    try {
      await kind.createAndEnqueue(
        _writer,
        db,
        id: _newId(n),
        user: config.user,
        device: config.name,
        n: n,
        now: DateTime.now().toUtc(),
        random: _random,
      );
      _count(_writes, 'created');
    } on Object catch (error) {
      _count(_errors, 'write:${error.runtimeType}');
      _lastError = '$error';
    } finally {
      _writing = false;
    }
  }

  Future<void> _editOne() async {
    if (_editing) return;
    _editing = true;
    final n = _edited++;
    final kind = _kinds[_random.nextInt(_kinds.length)];
    try {
      final edited = await kind.editRandomAndEnqueue(
        _writer,
        db,
        device: config.name,
        n: n,
        now: DateTime.now().toUtc(),
        random: _random,
      );
      _count(_writes, edited ? 'edited' : 'nothingToEdit');
    } on Object catch (error) {
      _count(_errors, 'edit:${error.runtimeType}');
      _lastError = '$error';
    } finally {
      _editing = false;
    }
  }

  Future<void> _deleteOne() async {
    final kind = _kinds[_random.nextInt(_kinds.length)];
    try {
      final deleted = await kind.deleteRandomAndEnqueue(
        _writer,
        db,
        now: DateTime.now().toUtc(),
        random: _random,
      );
      if (deleted) _count(_writes, 'deleted');
    } on Object catch (error) {
      _count(_errors, 'delete:${error.runtimeType}');
    }
  }

  /// Stops writing and syncs until nothing is queued — the first half of a
  /// convergence check — or until three syncs in a row changed nothing (the
  /// operations left are stuck). Says how many syncs it took and what is
  /// left.
  Future<void> _drain() async {
    _pauseWrites();
    final watch = Stopwatch()..start();
    var syncs = 0;
    var unchanged = 0;
    var pending = await _pending();
    while (pending > 0 &&
        unchanged < 3 &&
        watch.elapsed < const Duration(minutes: 5)) {
      syncs++;
      try {
        await engine.sync();
        await _readingsEngine?.sync();
      } on Object catch (error) {
        _count(_errors, 'drain:${error.runtimeType}');
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      final now = await _pending();
      unchanged = now == pending ? unchanged + 1 : 0;
      pending = now;
    }
    _control.send({
      'type': 'drained',
      'name': config.name,
      'syncs': syncs,
      'pending': pending,
      'stuck': (await engine.getStuckOperations()).length,
      'ms': watch.elapsedMilliseconds,
    });
  }

  /// Pulls once more — after every device drained — and says what this
  /// device holds: per kind, the live rows, the deleted ones, and a hash of
  /// every live row in its canonical form.
  Future<void> _settle() async {
    final watch = Stopwatch()..start();
    try {
      await engine.sync();
      await _readingsEngine?.sync();
    } on Object catch (error) {
      _count(_errors, 'settle:${error.runtimeType}');
    }
    final kinds = <String, Object?>{};
    for (final kind in _kinds) {
      final rows = await kind.canonicalRows(db);
      final counts = await kind.counts(db);
      kinds[kind.kind] = {
        'live': counts.live,
        'deleted': counts.deleted,
        'hash': hashRows(rows),
        'rows': {
          for (final MapEntry(:key, :value) in rows.entries)
            key: rowHash(value),
        },
      };
    }
    _control.send({
      'type': 'state',
      'name': config.name,
      'pending': await _pending(),
      'ms': watch.elapsedMilliseconds,
      'kinds': kinds,
    });
  }

  /// The canonical form of the rows the CLI names — to show a difference.
  Future<void> _rows(Map<String, Object?> command) async {
    final name = command['kind']! as String;
    final ids = {for (final id in command['ids']! as List<Object?>) '$id'};
    final kind = _kinds.firstWhere((k) => k.kind == name);
    final rows = await kind.canonicalRows(db);
    _control.send({
      'type': 'rows',
      'name': config.name,
      'kind': name,
      'rows': {for (final id in ids) id: rows[id]},
    });
  }

  Future<void> _fullResync(bool clearData) async {
    final watch = Stopwatch()..start();
    Object? failed;
    try {
      await engine.fullResync(clearData: clearData);
      await _readingsEngine?.fullResync(clearData: clearData);
    } on Object catch (error) {
      failed = error;
    }
    _control.send({
      'type': 'resynced',
      'name': config.name,
      'ms': watch.elapsedMilliseconds,
      'failed': failed?.toString(),
    });
  }

  Future<int> _pending() async {
    final row = await db
        .customSelect('SELECT count(*) AS n FROM sync_outbox')
        .getSingle();
    return row.data['n'] as int;
  }

  // ---------------------------------------------------------------------------
  // Pull at scale
  // ---------------------------------------------------------------------------

  Future<Map<String, Object?>> _pull() async {
    final kinds = {for (final kind in _mainKinds) kind.kind};
    final first = await _timed('first', () => engine.syncRun());
    Map<String, Object?>? index;
    if (config.search) index = await _index();
    final again = await _timed('fullResync', () => engine.fullResyncRun());
    final cleared = await _timed(
      'fullResyncClear',
      () => engine.fullResyncRun(clearData: true),
    );
    final rows = <String, Object?>{
      for (final kind in _mainKinds) kind.kind: (await kind.counts(db)).live,
    };
    return {
      'kinds': kinds.toList(),
      'first': first,
      'index': index,
      'fullResync': again,
      'fullResyncClear': cleared,
      'rows': rows,
      'db': await _dbStats(),
    };
  }

  /// Runs [body] and measures it: wall time, the requests and bytes it
  /// made, the highest RSS while it ran, and what the run reported.
  Future<Map<String, Object?>> _timed(
    String what,
    Future<SyncRunResult> Function() body,
  ) async {
    final before = Map<String, int>.of(_client.counters.requests);
    final bytesIn = _client.counters.bytesIn;
    final bytesOut = _client.counters.bytesOut;
    _client.counters
      ..takeStepLatencies()
      ..measuringStep = true;
    _rssMax = ProcessInfo.currentRss;
    final rssBefore = _rssMax;
    final watch = Stopwatch()..start();
    SyncRunResult? result;
    Object? failed;
    try {
      result = await body();
    } on Object catch (error) {
      failed = error;
    }
    watch.stop();
    final rss = ProcessInfo.currentRss;
    if (rss > _rssMax) _rssMax = rss;
    final requests = <String, int>{
      for (final MapEntry(:key, :value) in _client.counters.requests.entries)
        if (value - (before[key] ?? 0) > 0) key: value - (before[key] ?? 0),
    };
    _client.counters.measuringStep = false;
    final latencies = _client.counters.takeStepLatencies();
    _control.send({
      'type': 'progress',
      'name': config.name,
      'step': what,
      'ms': watch.elapsedMilliseconds,
    });
    return {
      'ms': watch.elapsedMilliseconds,
      'requests': requests,
      'bytesIn': _client.counters.bytesIn - bytesIn,
      'bytesOut': _client.counters.bytesOut - bytesOut,
      'rssBefore': rssBefore,
      'rssPeak': _rssMax,
      'rssAfter': rss,
      'latencies': {
        for (final MapEntry(:key, :value) in latencies.entries)
          key: _latencyJson(value),
      },
      'pushed': result?.stats.pushed,
      'pulled': result?.stats.pulled,
      'errors': result?.stats.errors,
      'firstError': result?.firstError?.message,
      'failed': failed?.toString(),
    };
  }

  /// The search engine over the device's searchable kinds: starts it (the
  /// first start queues every row), indexes everything, and searches once.
  Future<Map<String, Object?>> _index() async {
    final tables = <SearchSource>[
      for (final kind in _mainKinds)
        if (kind.kind == 'todos')
          db.todos
        else if (kind.kind == 'notes')
          db.notes,
    ];
    if (tables.isEmpty) return {'skipped': 'no searchable kind'};
    final search = _search = SearchEngine<DeviceDatabase>(
      db: db,
      tables: tables,
    );
    _rssMax = ProcessInfo.currentRss;
    final watch = Stopwatch()..start();
    await search.start(userId: config.user);
    final started = watch.elapsedMilliseconds;
    final stats = await search.indexNow();
    final indexed = watch.elapsedMilliseconds;
    final query = Stopwatch()..start();
    final found = await search.search(
      const SearchQuery(text: 'harbor', limit: 20),
    );
    query.stop();
    return {
      'startMs': started,
      'indexMs': indexed,
      'stats': '$stats',
      'searchMs': query.elapsedMilliseconds,
      'found': found.total,
      'rssPeak': _rssMax,
      'db': await _dbStats(),
    };
  }

  // ---------------------------------------------------------------------------
  // Push at scale
  // ---------------------------------------------------------------------------

  /// [DeviceConfig.pushOps] operations queued with no sync running (the
  /// device is offline), then one sync. Without [DeviceConfig.hotEdits]:
  /// rows made and each edited four times — with coalescing every row is
  /// one operation, without it five. With them: one row edited that often,
  /// beside [DeviceConfig.pushOps] other rows made once.
  Future<Map<String, Object?>> _push() async {
    final todos = _writer.forTable(const TodoKind().syncTable(db));
    final now = DateTime.now().toUtc();
    final queue = Stopwatch()..start();
    var queued = 0;
    String? hotId;
    final others = <String>[];
    if (config.hotEdits > 0) {
      final hot = const TodoKind().create(
        id: _newId(0),
        user: config.user,
        device: config.name,
        n: 0,
        now: now,
        random: _random,
      );
      hotId = hot.id;
      await todos.insertAndEnqueue(hot);
      queued++;
      var current = hot;
      // The hot row's edits first, then the other rows: the queue's head
      // is the hot row's backlog (edge-cases SP11, F-16).
      for (var i = 1; i < config.hotEdits; i++) {
        final next = const TodoKind().edit(
          current,
          device: config.name,
          n: i,
          now: now.add(Duration(milliseconds: i)),
        );
        await todos.replaceAndEnqueueDiff(
          before: current,
          after: next,
          baseUpdatedAt: current.updatedAt,
        );
        current = next;
        queued++;
      }
      for (var i = 0; i < config.pushOps; i++) {
        final row = await const TodoKind().createAndEnqueue(
          _writer,
          db,
          id: _newId(i + 1),
          user: config.user,
          device: config.name,
          n: i + 1,
          now: now,
          random: _random,
        );
        others.add(row.id);
        queued++;
      }
    } else {
      final rows = config.pushOps ~/ 5;
      for (var i = 0; i < rows; i++) {
        var row = await const TodoKind().createAndEnqueue(
          _writer,
          db,
          id: _newId(i),
          user: config.user,
          device: config.name,
          n: i,
          now: now,
          random: _random,
        );
        queued++;
        for (var e = 1; e < 5; e++) {
          final next = const TodoKind().edit(
            row,
            device: config.name,
            n: e,
            now: now.add(Duration(milliseconds: e)),
          );
          await todos.replaceAndEnqueueDiff(
            before: row,
            after: next,
            baseUpdatedAt: row.updatedAt,
          );
          row = next;
          queued++;
        }
      }
    }
    queue.stop();
    final outbox = await _pending();
    final dbQueued = await _dbStats();

    // Which push batch carried each acknowledged operation: when the
    // other rows went out, next to the hot row's backlog.
    var batches = 0;
    final batchOf = <String, int>{};
    final sub = engine.events.listen((event) {
      switch (event) {
        case PushBatchProcessedEvent():
          batches++;
        case OperationPushedEvent(:final entityId):
          batchOf[entityId] = batches;
        default:
      }
    });
    final push = await _timed(
      'push',
      () => engine.syncRun(pullKinds: const {}),
    );
    await sub.cancel();
    int? lastOther;
    for (final id in others) {
      final at = batchOf[id];
      if (at != null && (lastOther == null || at > lastOther)) lastOther = at;
    }
    return {
      'queued': queued,
      'queueMs': queue.elapsedMilliseconds,
      'outboxRows': outbox,
      'dbQueued': dbQueued,
      'push': push,
      'batches': batches,
      'pendingAfter': await _pending(),
      'hotRowBatch': hotId == null ? null : batchOf[hotId],
      'othersLastBatch': lastOther,
      'othersAcked': others.where(batchOf.containsKey).length,
    };
  }

  // ---------------------------------------------------------------------------
  // Big rows
  // ---------------------------------------------------------------------------

  /// [DeviceConfig.bigRows] notes of [DeviceConfig.bigRowBytes] each: written,
  /// then pushed in one sync.
  Future<Map<String, Object?>> _bigRows() async {
    final notes = NoteKind(bodyBytes: config.bigRowBytes);
    final write = Stopwatch()..start();
    _rssMax = ProcessInfo.currentRss;
    for (var i = 0; i < config.bigRows; i++) {
      await notes.createAndEnqueue(
        _writer,
        db,
        id: _newId(i),
        user: config.user,
        device: config.name,
        n: i,
        now: DateTime.now().toUtc(),
        random: _random,
      );
    }
    write.stop();
    final writeRss = _rssMax;
    final db1 = await _dbStats();
    final push = await _timed(
      'push',
      () => engine.syncRun(pullKinds: const {}),
    );
    return {
      'rows': config.bigRows,
      'bytesEach': config.bigRowBytes,
      'utf8BytesEach': utf8.encode(bigText(config.bigRowBytes)).length,
      'writeMs': write.elapsedMilliseconds,
      'writeRssPeak': writeRss,
      'dbAfterWrite': db1,
      'push': push,
      'pendingAfter': await _pending(),
    };
  }

  // ---------------------------------------------------------------------------
  // A big database
  // ---------------------------------------------------------------------------

  /// Fills the database with [DeviceConfig.ballastMegabytes] of synced-looking
  /// todos — rows the device has as if it had pulled them, with a cursor
  /// past them — then makes [DeviceConfig.bigDbSyncs] ordinary syncs of ten
  /// edits each, and times them.
  Future<Map<String, Object?>> _bigDb() async {
    final fill = Stopwatch()..start();
    var rows = 0;
    final target = config.ballastMegabytes * 1024 * 1024;
    final version = DateTime.utc(2026, 1, 1);
    // One commit per 20 000 rows, as a pull of 40 pages would make them.
    while ((await _dbStats())['bytes']! as int < target) {
      await db.batch((batch) {
        batch.insertAll(db.todos, [
          for (var i = 0; i < 20000; i++)
            TodosCompanion.insert(
              id: 'ballast-${(rows + i).toString().padLeft(9, '0')}',
              userId: Value(config.user),
              deviceId: const Value('SEED'),
              title: 'Seeded todo ${rows + i} ${_vocabulary(rows + i)}',
              description: Value(
                'A row this device holds as if it had pulled it: '
                '${_vocabulary(rows + i * 7)} ${_vocabulary(rows + i * 13)}',
              ),
              updatedAt: version,
            ),
        ]);
      });
      rows += 20000;
    }
    await db.cursors.set(
      'todos',
      Cursor(ts: version, lastId: 'ballast-${rows.toString().padLeft(9, '0')}'),
    );
    await CursorService(db).setLastFullResync(DateTime.now().toUtc());
    fill.stop();
    final filled = await _dbStats();

    final syncs = <Map<String, Object?>>[];
    for (var s = 0; s < config.bigDbSyncs; s++) {
      for (var e = 0; e < 10; e++) {
        await const TodoKind().editRandomAndEnqueue(
          _writer,
          db,
          device: config.name,
          n: s * 10 + e,
          now: DateTime.now().toUtc(),
          random: _random,
        );
      }
      syncs.add(await _timed('sync$s', () => engine.syncRun()));
    }
    final times = [for (final sync in syncs) sync['ms']! as int];
    return {
      'seededRows': rows,
      'fillMs': fill.elapsedMilliseconds,
      'db': filled,
      'syncMs': times,
      'syncP50': _latencyJson(times)['p50'],
      'syncMax': _latencyJson(times)['max'],
      'syncs': syncs,
    };
  }

  static String _vocabulary(int n) =>
      const ['harbor', 'cedar', 'violet', 'ember', 'quartz', 'meadow'][n % 6];

  // ---------------------------------------------------------------------------
  // Samples
  // ---------------------------------------------------------------------------

  /// Sends a sample; with [force] now, whether one is being taken or not.
  /// The heap census (a full collection) comes with it every
  /// [DeviceConfig.heapEvery], and with a forced one unless [withHeap] is
  /// false.
  Future<void> _sample({bool force = false, bool withHeap = true}) async {
    if (_sampling && !force) return;
    _sampling = true;
    try {
      final heapDue =
          _heap != null &&
          withHeap &&
          (force || DateTime.now().difference(_lastHeap) >= config.heapEvery);
      Map<String, Object?>? heap;
      if (heapDue) {
        _lastHeap = DateTime.now();
        try {
          heap = await _heap!.take();
        } on Object catch (error) {
          heap = {'failed': '$error'};
        }
      }
      final rows = <String, Object?>{};
      for (final kind in _kinds) {
        final counts = await kind.counts(db);
        rows[kind.kind] = counts.live;
      }
      final runLatencies = {
        for (final MapEntry(:key, :value) in _runLatencies.entries)
          key: [...value],
      };
      _runLatencies.clear();
      _control.send({
        'type': 'sample',
        'name': config.name,
        't': _seconds,
        'rss': ProcessInfo.currentRss,
        'rssMax': _rssMax,
        'db': await _dbStats(),
        'outbox': await _pending(),
        'rows': rows,
        'timers': census.toJson(),
        'wire': _client.counters.toJson(),
        'wireReadings': _readingsClient?.counters.toJson(),
        'requestLatencies': _client.counters.takeLatencies(),
        'runLatencies': runLatencies,
        'runs': {
          'started': _runsStarted,
          'completed': _runsCompleted,
          'failed': _runsFailed,
        },
        'events': {..._events},
        'errors': {..._errors},
        'writes': {..._writes, 'created': _created, 'edits': _edited},
        'renewals': renewals,
        'feed': _feed?.stats(),
        'heap': heap,
        'lastError': _lastError,
      });
    } on Object catch (error) {
      _count(_errors, 'sample:${error.runtimeType}');
    } finally {
      _sampling = false;
    }
  }

  Future<Map<String, Object?>> _dbStats() async {
    int size(String suffix) {
      final file = File('${config.dbPath}$suffix');
      return file.existsSync() ? file.lengthSync() : 0;
    }

    final pragma = await db
        .customSelect(
          'SELECT (SELECT page_count FROM pragma_page_count) AS pages, '
          '(SELECT page_size FROM pragma_page_size) AS pageSize, '
          '(SELECT freelist_count FROM pragma_freelist_count) AS free',
        )
        .getSingle();
    return {
      'bytes': size(''),
      'wal': size('-wal'),
      'journal': size('-journal'),
      'pages': pragma.data['pages'],
      'pageSize': pragma.data['pageSize'],
      'freePages': pragma.data['free'],
    };
  }

  static Map<String, Object?> _latencyJson(List<int> values) {
    if (values.isEmpty) return {'count': 0};
    final sorted = [...values]..sort();
    int at(double p) =>
        sorted[((p / 100 * sorted.length).ceil() - 1).clamp(
          0,
          sorted.length - 1,
        )];
    return {
      'count': sorted.length,
      'p50': at(50),
      'p95': at(95),
      'max': sorted.last,
    };
  }

  // ---------------------------------------------------------------------------
  // The end
  // ---------------------------------------------------------------------------

  Future<void> _shutdown() async {
    _pauseWrites();
    _sampler?.cancel();
    _rssWatch?.cancel();
    for (final watch in _watches) {
      await watch.cancel();
    }
    try {
      await _feed?.stop();
    } on Object catch (error) {
      _count(_errors, 'feed-stop:${error.runtimeType}');
    }
    _search?.dispose();
    engine.dispose();
    _readingsEngine?.dispose();
    _client.close();
    _readingsClient?.close();
    await _heap?.close();
    await db.close();
    _control.send({
      'type': 'bye',
      'name': config.name,
      'timers': census.toJson(),
      'errors': {..._errors},
    });
    await _commands?.cancel();
    await _control.close();
  }

  static void _count(Map<String, int> counts, String key) =>
      counts[key] = (counts[key] ?? 0) + 1;
}

/// A short hash of one row's canonical form.
String rowHash(String canonical) =>
    sha256.convert(utf8.encode(canonical)).toString().substring(0, 16);

/// One hash for a set of rows: their ids and row hashes, in id order.
String hashRows(Map<String, String> canonicalById) {
  final ids = canonicalById.keys.toList()..sort();
  final sink = StringBuffer();
  for (final id in ids) {
    sink
      ..write(id)
      ..write('\u0000')
      ..write(canonicalById[id])
      ..write('\n');
  }
  return sha256.convert(utf8.encode(sink.toString())).toString();
}
