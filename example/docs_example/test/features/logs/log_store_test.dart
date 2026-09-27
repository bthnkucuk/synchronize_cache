import 'package:docs_example/core/logging/log_store_observer.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/device_search.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';
import 'package:talker/talker.dart';

/// The log's store on its own: a line talker writes goes through the
/// observer into the `logs` table, the device's search engine indexes it
/// — searchable within one pass, in its `level/type` scope — and the table
/// keeps the last N lines, pruned in the write that brings new ones.
void main() {
  late DeviceDatabase db;
  late DeviceSearch search;
  late LogStore store;

  LogStore storeOf({int keep = LogStore.defaultKeep, int burst = 50}) =>
      LogStore(db: db, search: search, keep: keep, burst: burst);

  setUp(() {
    db = DeviceDatabase(NativeDatabase.memory());
    search = DeviceSearch(db: db, tables: [LogStore.searchTable(db)]);
    store = storeOf();
  });
  tearDown(() async {
    await store.close();
    search.dispose();
    await db.close();
  });

  /// A talker whose every line goes to [sink].
  Talker talkerFor(LogSink sink) {
    final observer = LogStoreObserver()..attach(sink);
    return Talker(
      observer: observer,
      settings: TalkerSettings(useConsoleLogs: false, useHistory: false),
    );
  }

  SearchEngine<DeviceDatabase> engine() => search.engine;

  test('a line talker writes lands in the table with its level, type, '
      'error and stack trace', () async {
    final talker = talkerFor(store);
    writeLog(
      talker,
      LogTopic.sync,
      'Push failed for the quokka outbox',
      level: LogLevel.error,
      error: StateError('socket closed'),
      stackTrace: StackTrace.fromString('#0 push (sync.dart:12)'),
    );
    talker.info('A plain line');
    await store.flush();

    final rows = await db.select(db.logs).get();
    expect(rows, hasLength(2));
    final error = rows.firstWhere((row) => row.level == 'error');
    expect(error.type, 'sync');
    expect(error.scope, 'error/sync');
    expect(error.message, 'Push failed for the quokka outbox');
    expect(error.error, contains('socket closed'));
    expect(error.stackTrace, contains('sync.dart:12'));
    final info = rows.firstWhere((row) => row.level == 'info');
    expect(info.type, 'info');
    expect(info.scope, 'info/info');
  });

  test('a line logged is searchable within one pass — its head, and its '
      'error and stack trace — and its scope is offered and counted', () async {
    final talker = talkerFor(store);
    writeLog(
      talker,
      LogTopic.sync,
      'Push failed for the quokka outbox',
      level: LogLevel.error,
      error: StateError('socket closed by the wombat'),
    );
    writeLog(talker, LogTopic.route, '/ → /logs (push)');
    await store.flush();
    await search.start();
    await engine().indexNow();

    final results = await engine().search(
      const SearchQuery(text: 'quokka', kinds: {LogStore.kind}),
    );
    expect(results.hits, hasLength(1));
    final hit = results.hits.single;
    expect(hit.plainTitle, 'error sync');
    expect(
      hit.description.where((s) => s.isMatch).map((s) => s.text.toLowerCase()),
      ['quokka'],
    );
    final row = (await engine().rowsOf<LogEntry>(results.hits))[hit]!;
    expect(row.message, 'Push failed for the quokka outbox');

    // The error is content: found, and marked in the snippet.
    final byError = await engine().search(
      const SearchQuery(text: 'wombat', kinds: {LogStore.kind}),
    );
    expect(byError.hits.single.id, hit.id);
    expect(byError.hits.single.snippet.where((s) => s.isMatch), isNotEmpty);

    // The scope narrows a search, and is offered and counted.
    expect(await engine().scopesOf(LogStore.kind), [
      'error/sync',
      'info/route',
    ]);
    expect(await store.watchScopeCounts().first, {
      'error/sync': 1,
      'info/route': 1,
    });
    final narrowed = await engine().search(
      const SearchQuery(
        text: 'quokka',
        kinds: {LogStore.kind},
        scopes: {'info/route'},
      ),
    );
    expect(narrowed.hits, isEmpty);
  });

  test('the table keeps the last N lines, pruned in the write that brings '
      'new ones — and the index follows', () async {
    await store.close();
    store = storeOf(keep: 5);
    final start = DateTime(2026, 9, 28, 12);
    for (var i = 0; i < 8; i++) {
      store.add(
        TalkerLog(
          'Line $i of the capybara log',
          key: 'sync',
          logLevel: LogLevel.info,
          time: start.add(Duration(seconds: i)),
        ),
      );
    }
    await store.flush();

    final kept = await store.latest(const LogFilter());
    expect(kept.map((entry) => entry.message), [
      for (var i = 7; i >= 3; i--) 'Line $i of the capybara log',
    ]);

    await search.start();
    await engine().indexNow();
    final results = await engine().search(
      const SearchQuery(text: 'capybara', kinds: {LogStore.kind}, limit: 50),
    );
    expect(results.total, 5);

    // Two more: the two oldest go.
    for (var i = 8; i < 10; i++) {
      store.add(
        TalkerLog(
          'Line $i of the capybara log',
          key: 'sync',
          logLevel: LogLevel.info,
          time: start.add(Duration(seconds: i)),
        ),
      );
    }
    await store.flush();
    await engine().indexNow();
    expect(await store.count(const LogFilter()), 5);
    expect(
      (await store.latest(const LogFilter())).last.message,
      'Line 5 of the capybara log',
    );
    expect(
      (await engine().search(
        const SearchQuery(text: 'capybara', kinds: {LogStore.kind}),
      )).total,
      5,
    );
  });

  test('a burst is written in one go, the indexing paused around it', () async {
    await store.close();
    store = storeOf(burst: 10);
    await search.start();
    for (var i = 0; i < 25; i++) {
      store.add(
        TalkerLog('Burst line $i', key: 'state', logLevel: LogLevel.debug),
      );
    }
    await store.flush();
    expect(engine().isPaused, isFalse);
    expect(await store.count(const LogFilter()), 25);
    await engine().indexNow();
    expect(
      (await engine().search(
        const SearchQuery(text: 'burst', kinds: {LogStore.kind}),
      )).total,
      25,
    );
  });

  test('the filter narrows by level, type and time together', () async {
    final now = DateTime(2026, 9, 28, 12);
    void add(String message, String level, String type, Duration ago) =>
        store.add(
          TalkerLog(
            message,
            key: type,
            logLevel: LogLevel.values.byName(level),
            time: now.subtract(ago),
          ),
        );
    add('old sync error', 'error', 'sync', const Duration(hours: 2));
    add('new sync error', 'error', 'sync', const Duration(minutes: 1));
    add('new route info', 'info', 'route', const Duration(minutes: 1));
    add('new sync warning', 'warning', 'sync', const Duration(minutes: 2));
    await store.flush();

    Future<List<String>> messages(LogFilter filter) async => [
      for (final entry in await store.latest(filter)) entry.message,
    ];
    expect(await messages(const LogFilter(levels: {'error'})), [
      'new sync error',
      'old sync error',
    ]);
    expect(await messages(const LogFilter(types: {'sync'})), hasLength(3));
    expect(
      await messages(
        LogFilter(
          levels: const {'error', 'warning'},
          types: const {'sync'},
          from: now.subtract(const Duration(hours: 1)),
        ),
      ),
      ['new sync error', 'new sync warning'],
    );
  });

  test('clearing empties the table, and the index follows', () async {
    final talker = talkerFor(store);
    talker.info('Something about a pangolin');
    await store.flush();
    await search.start();
    await engine().indexNow();

    expect(await store.clear(), 1);
    await engine().indexNow();
    expect(await store.count(const LogFilter()), 0);
    expect(
      (await engine().search(
        const SearchQuery(text: 'pangolin', kinds: {LogStore.kind}),
      )).hits,
      isEmpty,
    );
  });

  test('the observer keeps what was written before a store was there, and '
      'nothing once it is detached', () async {
    final observer = LogStoreObserver();
    final talker = Talker(
      observer: observer,
      settings: TalkerSettings(useConsoleLogs: false, useHistory: false),
    );
    talker.info('Before the database opened');
    observer.attach(store);
    talker.info('After');
    observer.detach(store);
    talker.info('While closing');
    await store.flush();

    expect([
      for (final entry in await store.latest(const LogFilter())) entry.message,
    ], unorderedEquals(['Before the database opened', 'After']));
  });
}
