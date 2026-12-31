import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:leak_tracker/leak_tracker.dart';
import 'package:search_engine/search_engine.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/test_database.dart';
import 'support/test_database.drift.dart';

typedef _TrackedRef = (WeakReference<Object>, String);

const _foxesQuery = SearchQuery(text: 'foxes');
const _notesKinds = {'notes'};
const _debounceDuration = Duration(seconds: 30);
const _gcTimeout = Duration(seconds: 10);
const _waitTimeout = Duration(seconds: 5);
const _stepDuration = Duration(milliseconds: 50);
const _shortDebounce = Duration(milliseconds: 5);

const _fastConfig = SearchConfig(
  indexDebounce: _debounceDuration,
  backoffMin: Duration.zero,
  backoffMax: Duration.zero,
  watchThrottle: Duration(milliseconds: 10),
);

const _armedTimersConfig = SearchConfig(
  indexDebounce: _debounceDuration,
  backoffMin: Duration(minutes: 5),
  backoffMax: Duration(minutes: 10),
  watchThrottle: _gcTimeout,
);

void _retainSentinel(Object sentinel) {
  expect(sentinel, isNotNull);
}

Future<void> _expectCollected(Iterable<_TrackedRef> trackedRefs) async {
  await Future<void>.delayed(Duration.zero);
  await forceGC(fullGcCycles: defaultNumberOfGcCycles, timeout: _gcTimeout);
  for (final (ref, label) in trackedRefs) {
    String? retainingPath;
    if (ref.target != null) {
      try {
        retainingPath = await formattedRetainingPath(ref);
      } on Object {
        // VM service is unavailable under standard `dart test`.
      }
    }
    expect(
      ref.target,
      isNull,
      reason: retainingPath ?? '$label was not garbage collected',
    );
  }
}

/// Runs [work] in its own stack frame so the engine is unreachable before GC.
Future<(WeakReference<SearchEngine<TestDatabase>>, R)> _runIsolated<R>(
  TestDatabase database,
  Future<R> Function(SearchEngine<TestDatabase> engine) work, {
  List<SearchSource>? tables,
  SearchConfig config = _fastConfig,
}) async {
  final engine = _createEngine(database, tables: tables, config: config);
  try {
    return (WeakReference(engine), await work(engine));
  } finally {
    engine.dispose();
  }
}

SearchEngine<TestDatabase> _createEngine(
  TestDatabase database, {
  List<SearchSource>? tables,
  SearchConfig config = _fastConfig,
}) => SearchEngine(
  db: database,
  tables: tables ?? [database.notes],
  config: config,
);

List<Stream<Object?>> _liveStreams(
  SearchEngine<TestDatabase> engine,
  Stream<String> queryInput, [
  Duration debounce = _shortDebounce,
]) => [
  engine.watch(_foxesQuery),
  engine.results(queryInput, debounce: debounce),
  engine.watchIndexState(),
  engine.watchScopesOf('notes'),
];

Future<void> _waitAll(List<Completer<void>> completers) =>
    Future.wait([for (final completer in completers) completer.future])
        .timeout(_waitTimeout);

String? _poisonArticleTitle(Article article) => article.id == 'poison'
    ? throw StateError('poison article')
    : article.headline;

/// Blocks the first `SELECT` during `start()` to race `dispose()` mid-flight.
final class _StartGate extends QueryInterceptor {
  _StartGate(this._onEnter, this._gate);

  final void Function() _onEnter;
  final Future<void> _gate;
  var _tripped = false;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> arguments,
  ) async {
    if (!_tripped) {
      _tripped = true;
      _onEnter();
      await _gate;
    }
    return super.runSelect(executor, statement, arguments);
  }
}

TestDatabase _openGatedDatabase(void Function() onEnter, Future<void> gate) =>
    TestDatabase(
      NativeDatabase.memory().interceptWith(_StartGate(onEnter, gate)),
    );

void _withFakeAsync({
  TestDatabase Function()? openDatabase,
  List<SearchSource> Function(TestDatabase database)? tables,
  bool startEngine = true,
  void Function()? onFinally,
  required void Function(
    FakeAsync async,
    TestDatabase database,
    SearchEngine<TestDatabase> engine,
  )
  body,
}) {
  fakeAsync((async) {
    final database = (openDatabase ?? TestDatabase.new)();
    final engine = _createEngine(
      database,
      tables: tables?.call(database),
      config: _armedTimersConfig,
    );
    try {
      if (startEngine) {
        var started = false;
        unawaited(engine.start(userId: 'u1').then((_) => started = true));
        async.elapse(const Duration(seconds: 1));
        expect(started, isTrue);
      }
      body(async, database, engine);
    } finally {
      engine.dispose();
      onFinally?.call();
      unawaited(database.close());
      async.flushMicrotasks();
    }
  });
}

Future<WeakReference<SearchEngine<TestDatabase>>> _exerciseFullLifecycle(
  TestDatabase database,
  StreamController<String> queryInput,
  StreamController<String?> authInput,
) async {
  final (engineRef, _) = await _runIsolated(
    database,
    tables: [
      notesWithContent(database),
      database.tags,
      articlesOf(database, title: _poisonArticleTitle),
    ],
    config: _armedTimersConfig,
    (engine) async {
      final resultsReady = Completer<void>();
      final subscriptions = [
        engine.followUser(authInput.stream),
        engine.events.listen((_) {}),
        engine.watch(_foxesQuery).listen((_) {}),
        engine.results(queryInput.stream, debounce: _shortDebounce).listen((
          result,
        ) {
          if (result.total > 0 && !resultsReady.isCompleted) {
            resultsReady.complete();
          }
        }),
        engine.watchIndexState().listen((_) {}),
        engine.watchScopesOf('notes').listen((_) {}),
      ];
      try {
        authInput.add('u1');
        await eventually(() async => engine.userId == 'u1');
        await putNote(database, id: 'n1', title: 'foxes', projectId: 'p1');
        await putNode(database, id: 'nd1', noteId: 'n1', body: 'rhubarb');
        await putTag(database, id: 't1', label: 'foxes tag');
        await putArticle(database, id: 'poison', headline: 'backoff');
        await engine.indexNow();

        queryInput.add('foxes');
        await resultsReady.future.timeout(_waitTimeout);

        engine.pause();
        await putNote(
          database,
          id: 'n2',
          title: 'paused foxes',
          projectId: 'p2',
        );
        engine.resume();
        await engine.rebuild(kinds: _notesKinds);
        final notesTable = DriftFtsSearchTransport.tableOf('notes', 'u1', 1);
        await database.customStatement('DELETE FROM ${notesTable}_data');
        await engine.search(_foxesQuery);
        await engine.verify(kinds: _notesKinds);
        await engine.optimize(kinds: _notesKinds);
        await engine.getStuckDocuments();
      } finally {
        await Future.wait([
          for (final subscription in subscriptions) subscription.cancel(),
        ]);
      }
    },
  );
  return engineRef;
}

Future<List<_TrackedRef>> _exerciseUncancelledStreams(
  TestDatabase database,
  StreamController<String> queryInput,
) async {
  final doneCompleters = [for (var i = 0; i < 4; i++) Completer<void>()];
  final (engineRef, sentinelRefs) = await _runIsolated(database, (
    engine,
  ) async {
    final streams = _liveStreams(engine, queryInput.stream);
    final sentinels = [for (var i = 0; i < streams.length; i++) Object()];
    final resultsReady = Completer<void>();

    for (var i = 0; i < streams.length; i++) {
      final sentinel = sentinels[i];
      final done = doneCompleters[i];
      // Intentionally keep each stream running until dispose() closes it.
      unawaited(
        streams[i]
            .forEach((event) {
              _retainSentinel(sentinel);
              if (i == 1 &&
                  event is SearchResults &&
                  event.total > 0 &&
                  !resultsReady.isCompleted) {
                resultsReady.complete();
              }
            })
            .then((_) => done.complete(), onError: done.completeError),
      );
    }

    await engine.start(userId: 'u1');
    await putNote(database, id: 'n1', title: 'foxes', projectId: 'p1');
    await engine.indexNow();
    queryInput.add('foxes');
    await resultsReady.future.timeout(_waitTimeout);

    return [
      for (var i = 0; i < sentinels.length; i++)
        (WeakReference(sentinels[i]), 'live-stream-sentinel-$i'),
    ];
  });

  await _waitAll(doneCompleters);
  return [(engineRef, 'disposed SearchEngine'), ...sentinelRefs];
}

Future<WeakReference<SearchEngine<TestDatabase>>> _churnSingleEngine(
  TestDatabase database,
  int iteration,
) async {
  final userId = iteration.isEven ? 'u1' : 'u2';
  final (engineRef, _) = await _runIsolated(
    database,
    tables: [database.notes, database.tags],
    (engine) async {
      final subscription = engine.watch(_foxesQuery).listen((_) {});
      try {
        await engine.start(userId: userId);
        await putNote(
          database,
          id: 'n-$iteration',
          userId: userId,
          title: 'foxes $iteration',
        );
        await engine.indexNow();
        expect((await engine.search(_foxesQuery)).total, greaterThan(0));
      } finally {
        await subscription.cancel();
      }
    },
  );
  return engineRef;
}

Future<List<_TrackedRef>> _churnSubscribers(
  SearchEngine<TestDatabase> engine,
  StreamController<String> sharedInput,
  int iteration,
) async {
  final localInput = StreamController<String>();
  final streams = _liveStreams(engine, localInput.stream);
  final readyCompleters = [for (var i = 0; i < 4; i++) Completer<void>()];
  final sentinels = [for (var i = 0; i < 6; i++) Object()];
  final subscriptions = [
    for (var i = 0; i < 4; i++)
      streams[i].listen((_) {
        _retainSentinel(sentinels[i]);
        if (!readyCompleters[i].isCompleted) {
          readyCompleters[i].complete();
        }
      }),
    engine
        .results(sharedInput.stream, debounce: _shortDebounce)
        .listen((_) => _retainSentinel(sentinels[4])),
    engine.events.listen((_) => _retainSentinel(sentinels[5])),
  ];
  try {
    localInput.add('foxes');
    await _waitAll(readyCompleters);
  } finally {
    await Future.wait([
      for (final subscription in subscriptions) subscription.cancel(),
    ]);
    await localInput.close();
  }
  return [
    for (var i = 0; i < sentinels.length; i++)
      (WeakReference(sentinels[i]), 'subscriber-$iteration-$i'),
    (WeakReference(localInput), 'local-input-$iteration'),
  ];
}

Future<List<_TrackedRef>> _exerciseAndCloseDatabase() async {
  final database = TestDatabase();
  try {
    final (engineRef, _) = await _runIsolated(
      database,
      tables: [notesWithContent(database), database.tags],
      (engine) async {
        final subscription = engine.watch(_foxesQuery).listen((_) {});
        try {
          await engine.start(userId: 'u1');
          await putNote(database, id: 'n1', title: 'foxes root');
          await putNode(database, id: 'nd1', noteId: 'n1', body: 'root body');
          await engine.indexNow();
          await engine.rebuild(kinds: _notesKinds);
        } finally {
          await subscription.cancel();
        }
      },
    );
    return [
      (engineRef, 'SearchEngine'),
      (WeakReference(database), 'closed TestDatabase'),
    ];
  } finally {
    await database.close();
  }
}

Future<List<_TrackedRef>> _exerciseMidContentDispose(
  TestDatabase database,
  String label,
  void Function(Completer<String> completer) settle,
) async {
  final contentRequested = Completer<void>();
  final contentCompleter = Completer<String>();
  final callbackSentinel = Object();
  final source = notesWithContent(
    database,
    content: (_) {
      _retainSentinel(callbackSentinel);
      contentRequested.complete();
      return contentCompleter.future;
    },
  );
  final (engineRef, _) = await _runIsolated(
    database,
    tables: [source],
    config: quiet,
    (engine) async {
      await engine.start(userId: 'u1');
      await putNote(database, id: 'n-mid', title: 'midflight');
      final indexPass = engine.indexNow();
      await contentRequested.future;
      engine.dispose();
      await indexPass.timeout(_waitTimeout);
      settle(contentCompleter);
      await pumpEventQueue();
    },
  );
  return [
    (engineRef, 'SearchEngine ($label)'),
    (WeakReference(callbackSentinel), 'content sentinel ($label)'),
  ];
}

void main() {
  test('GC: disposed engine GCs while DB & streams stay open', () async {
    final database = openDatabase();
    final queryInput = StreamController<String>.broadcast();
    final authInput = StreamController<String?>.broadcast();
    addTearDown(queryInput.close);
    addTearDown(authInput.close);

    final engineRef = await _exerciseFullLifecycle(
      database,
      queryInput,
      authInput,
    );
    await _expectCollected([(engineRef, 'SearchEngine')]);
    expect(queryInput.hasListener, isFalse);
    expect(authInput.hasListener, isFalse);
    expect(await database.select(database.notes).get(), hasLength(2));
  });

  test('GC: uncancelled streams close & release on dispose()', () async {
    final database = openDatabase();
    final queryInput = StreamController<String>.broadcast();
    addTearDown(queryInput.close);

    await _expectCollected(
      await _exerciseUncancelledStreams(database, queryInput),
    );
    expect(queryInput.hasListener, isFalse);
  });

  test('GC: 10x SearchEngine churn on open DB collects all', () async {
    final database = openDatabase();
    final refs = [
      for (var i = 0; i < 10; i++)
        (await _churnSingleEngine(database, i), 'engine#$i'),
    ];
    await _expectCollected(refs);
    expect(await database.select(database.notes).get(), hasLength(10));
  });

  test('GC: closing DB after engine.dispose() releases both', () async {
    await _expectCollected(await _exerciseAndCloseDatabase());
  });

  test('churn: 20x stream churn releases sentinels & inputs', () async {
    final database = openDatabase();
    final sharedInput = StreamController<String>.broadcast();
    addTearDown(sharedInput.close);

    final engine = engineFor(
      database,
      tables: [database.notes],
      config: _fastConfig,
    );
    await engine.start(userId: 'u1');
    await putNote(database, id: 'n1', title: 'foxes', projectId: 'p1');
    await engine.indexNow();

    final refs = [
      for (var i = 0; i < 20; i++)
        ...await _churnSubscribers(engine, sharedInput, i),
    ];
    await _expectCollected(refs);
    expect(sharedInput.hasListener, isFalse);
    expect((await engine.search(_foxesQuery)).total, 1);
  });

  test(
    'churn: cancelled results() subscriptions release caller Zones',
    () async {
      final database = openDatabase();
      final engine = engineFor(
        database,
        tables: [database.notes],
        config: _fastConfig,
      );
      await engine.start(userId: 'u1');

      Future<List<_TrackedRef>> churn() async {
        final refs = <_TrackedRef>[];
        for (var i = 0; i < 10; i++) {
          final input = StreamController<String>();
          final zoneSentinel = Object();
          refs.add((WeakReference(zoneSentinel), 'results-zone-$i'));
          final stream = runZoned(
            () => engine.results(input.stream),
            zoneValues: {#sentinel: zoneSentinel},
          );
          final subscription = stream.listen((_) {});
          await subscription.cancel();
          await input.close();
        }
        return refs;
      }

      await _expectCollected(await churn());
    },
  );

  final midContentOutcomes = [
    ('value', (Completer<String> completer) => completer.complete('late body')),
    (
      'error',
      (Completer<String> completer) =>
          completer.completeError(StateError('boom')),
    ),
  ];
  for (final (label, settle) in midContentOutcomes) {
    test('race: dispose() during content callback -> late $label', () async {
      final database = openDatabase();
      final uncaughtErrors = <Object>[];
      late List<_TrackedRef> refs;

      await runZonedGuarded(() async {
        refs = await _exerciseMidContentDispose(database, label, settle);
      }, (error, _) => uncaughtErrors.add(error));
      expect(uncaughtErrors, isEmpty);
      await _expectCollected(refs);

      if (label == 'value') {
        final verifier = engineFor(database, tables: [database.notes]);
        await verifier.start(userId: 'u1');
        final result = await verifier.search(
          const SearchQuery(text: 'late body'),
        );
        expect(result.hits, isEmpty);
      }
    });
  }

  test('race: dispose() during mid-flight start() GCs engine', () async {
    final entered = Completer<void>();
    final gate = Completer<void>();
    final database = _openGatedDatabase(entered.complete, gate.future);
    addTearDown(database.close);

    final (engineRef, _) = await _runIsolated(database, config: quiet, (
      engine,
    ) async {
      final starting = engine.start(userId: 'u1');
      await entered.future;
      engine.dispose();
      gate.complete();
      try {
        await starting;
      } on StateError {
        // Acceptable if disposed cleanly without attaching listeners.
      }
    });
    await _expectCollected([
      (engineRef, 'SearchEngine disposed mid-flight start()'),
    ]);
  });

  test('fakeAsync: zero timers after dispose() with armed timers', () {
    late StreamController<String> queryInput;
    _withFakeAsync(
      tables: (database) => [
        database.notes,
        articlesOf(database, title: _poisonArticleTitle),
      ],
      onFinally: () => unawaited(queryInput.close()),
      body: (async, database, engine) {
        queryInput = StreamController<String>();
        var drained = false;
        unawaited(putArticle(database, id: 'poison', headline: 'x'));
        async.flushMicrotasks();
        unawaited(engine.indexNow().then((_) => drained = true));
        async.elapse(const Duration(seconds: 1));
        expect(drained, isTrue);

        final subscriptions = [
          for (final stream in _liveStreams(
            engine,
            queryInput.stream,
            _debounceDuration,
          ))
            stream.listen((_) {}),
        ];
        queryInput.add('foxes');
        unawaited(putNote(database, id: 'n1', title: 'foxes debounce'));
        async.elapse(_stepDuration);
        expect(async.pendingTimers, isNotEmpty);

        engine.dispose();
        unawaited(
          Future.wait([
            for (final subscription in subscriptions) subscription.cancel(),
          ]),
        );
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty);
        async.elapse(const Duration(days: 30));
        expect(async.pendingTimers, isEmpty);
      },
    );
  });

  test('fakeAsync: dispose() cancels in-flight contentTimeout', () {
    var contentRequested = false;
    late Completer<String> contentCompleter;
    _withFakeAsync(
      onFinally: () {
        if (!contentCompleter.isCompleted) {
          contentCompleter.complete('late');
        }
      },
      tables: (database) {
        contentCompleter = Completer<String>();
        return [
          notesWithContent(
            database,
            content: (_) {
              contentRequested = true;
              return contentCompleter.future;
            },
          ),
        ];
      },
      body: (async, database, engine) {
        var indexDone = false;
        unawaited(putNote(database, id: 'n1', title: 'slow'));
        async.flushMicrotasks();
        unawaited(engine.indexNow().then((_) => indexDone = true));
        async.elapse(_stepDuration);
        expect(contentRequested, isTrue);

        engine.dispose();
        async.elapse(Duration.zero);
        expect(indexDone, isTrue);
        expect(async.pendingTimers, isEmpty, reason: 'contentTimeout leak');
      },
    );
  });

  test('fakeAsync: dispose() during mid-flight start() -> 0 timers', () {
    var entered = false;
    late Completer<void> gate;
    _withFakeAsync(
      openDatabase: () {
        gate = Completer<void>();
        return _openGatedDatabase(() => entered = true, gate.future);
      },
      startEngine: false,
      onFinally: () {
        if (!gate.isCompleted) {
          gate.complete();
        }
      },
      body: (async, database, engine) {
        var startDone = false;
        unawaited(
          engine
              .start(userId: 'u1')
              .catchError((Object _) {})
              .whenComplete(() => startDone = true),
        );
        async.elapse(_stepDuration);
        expect(entered, isTrue);

        engine.dispose();
        gate.complete();
        async.elapse(_stepDuration);
        expect(startDone, isTrue);
        expect(async.pendingTimers, isEmpty, reason: 'start() armed timer');
      },
    );
  });

  test('fakeAsync: dispose() during retryStuckDocuments() -> 0 timers', () {
    _withFakeAsync(
      body: (async, database, engine) {
        unawaited(engine.retryStuckDocuments().catchError((Object _) {}));
        engine.dispose();
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty, reason: 'retryStuck timer leak');
      },
    );
  });
}
