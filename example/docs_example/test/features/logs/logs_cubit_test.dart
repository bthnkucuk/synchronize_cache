import 'dart:convert';

import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/database/device_search.dart';
import 'package:docs_example/features/logs/cubit/logs_cubit.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/talker.dart';

/// The log on screen, without a screen: what the URL asks for, from the
/// table or from the search engine — the level, the type and the time
/// narrowing together, a search on top of them — live until paused, and
/// copied or saved as the filtered lines, all of them.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 9, 28, 12);
  late DeviceDatabase db;
  late DeviceSearch search;
  late LogStore store;
  late ValueNotifier<Map<String, String>> queries;

  setUp(() async {
    db = DeviceDatabase(NativeDatabase.memory());
    search = DeviceSearch(db: db, tables: [LogStore.searchTable(db)]);
    store = LogStore(db: db, search: search, clock: () => now);
    queries = ValueNotifier(const {});
    await search.start();
  });
  tearDown(() async {
    await store.close();
    search.dispose();
    await db.close();
  });

  void add(
    String message, {
    String level = 'info',
    String type = 'sync',
    Duration ago = Duration.zero,
    Object? error,
  }) => store.add(
    TalkerLog(
      message,
      key: type,
      logLevel: LogLevel.values.byName(level),
      error: error is Error ? error : null,
      exception: error is Error ? null : error,
      time: now.subtract(ago),
    ),
  );

  /// Writes what was added and indexes it.
  Future<void> commit() async {
    await store.flush();
    await search.engine.indexNow();
  }

  LogsCubit cubitFor(LogsQuery query, {LogFileSaver? save}) {
    queries.value = query.applyToQueries(const {});
    final cubit = LogsCubit(
      queries: queries,
      store: store,
      debounce: Duration.zero,
      clock: () => now,
      save: save ?? (name, content, {required mimeType}) async => 'nowhere',
    );
    addTearDown(cubit.close);
    return cubit;
  }

  /// The first state of [cubit] that answers [test] — its current query
  /// by default.
  Future<LogsState> answer(
    LogsCubit cubit, {
    bool Function(LogsState state)? test,
  }) async {
    for (var i = 0; i < 400; i++) {
      final state = cubit.value;
      if (state.answered && (test == null || test(state))) return state;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    throw StateError('No answer: ${cubit.value.query}');
  }

  List<String> messages(LogsState state) => [
    for (final line in state.lines) line.entry.message,
  ];

  /// The same four lines for every filter test: two errors of sync — one
  /// two hours old — a route line, and a warning of sync, each mentioning
  /// an animal.
  Future<void> seed() async {
    add(
      'old sync error: the quokka queue',
      level: 'error',
      ago: const Duration(hours: 2),
    );
    add(
      'new sync error: the quokka queue',
      level: 'error',
      ago: const Duration(minutes: 1),
    );
    add(
      'route to the quokka page',
      type: 'route',
      ago: const Duration(seconds: 90),
    );
    add(
      'sync warning: the wombat waits',
      level: 'warning',
      ago: const Duration(minutes: 2),
    );
    await commit();
  }

  group('the filters combine as AND, and a search ANDs on top', () {
    for (final (name, query, expected) in <(String, LogsQuery, List<String>)>[
      (
        'nothing',
        const LogsQuery(),
        [
          'new sync error: the quokka queue',
          'route to the quokka page',
          'sync warning: the wombat waits',
          'old sync error: the quokka queue',
        ],
      ),
      (
        'a level',
        const LogsQuery(levels: {'error'}),
        [
          'new sync error: the quokka queue',
          'old sync error: the quokka queue',
        ],
      ),
      (
        'a type',
        const LogsQuery(types: {'route'}),
        ['route to the quokka page'],
      ),
      (
        'levels and a type',
        const LogsQuery(levels: {'error', 'warning'}, types: {'sync'}),
        [
          'new sync error: the quokka queue',
          'sync warning: the wombat waits',
          'old sync error: the quokka queue',
        ],
      ),
      (
        'a level and the last hour',
        const LogsQuery(levels: {'error'}, since: LogsSince.hour),
        ['new sync error: the quokka queue'],
      ),
      (
        'a search',
        const LogsQuery(text: 'quokka'),
        [
          'new sync error: the quokka queue',
          'route to the quokka page',
          'old sync error: the quokka queue',
        ],
      ),
      (
        'a search and a level',
        const LogsQuery(text: 'quokka', levels: {'error'}),
        [
          'new sync error: the quokka queue',
          'old sync error: the quokka queue',
        ],
      ),
      (
        'a search, a level, a type and the last hour',
        const LogsQuery(
          text: 'quokka',
          levels: {'error', 'info'},
          types: {'sync'},
          since: LogsSince.hour,
        ),
        ['new sync error: the quokka queue'],
      ),
      (
        'tags in the search',
        const LogsQuery(text: '#error quokka'),
        [
          'new sync error: the quokka queue',
          'old sync error: the quokka queue',
        ],
      ),
      (
        'tags alone',
        const LogsQuery(text: '#route'),
        ['route to the quokka page'],
      ),
      (
        'a level no line has',
        const LogsQuery(text: 'quokka', levels: {'critical'}),
        <String>[],
      ),
      (
        'oldest first',
        const LogsQuery(levels: {'error'}, order: LogsOrder.oldest),
        [
          'old sync error: the quokka queue',
          'new sync error: the quokka queue',
        ],
      ),
    ]) {
      test(name, () async {
        await seed();
        final state = await answer(cubitFor(query));
        expect(messages(state), expected);
        expect(state.total, expected.length);
      });
    }

    test(
      'a search marks the words it found in the head of the message',
      () async {
        await seed();
        final state = await answer(cubitFor(const LogsQuery(text: 'wombat')));
        final head = state.lines.single.head!;
        expect(head.where((segment) => segment.isMatch).map((s) => s.text), [
          'wombat',
        ]);
      },
    );
  });

  test('the list follows the log as it is written — and stands still while '
      'paused', () async {
    await seed();
    final cubit = cubitFor(const LogsQuery(levels: {'error'}));
    expect(await answer(cubit), isA<LogsState>());
    expect(cubit.value.lines, hasLength(2));

    add('another sync error', level: 'error');
    await commit();
    await answer(cubit, test: (state) => state.lines.length == 3);
    expect(cubit.value.lines.first.entry.message, 'another sync error');

    cubit.pause();
    expect(cubit.value.paused, isTrue);
    add('an error while paused', level: 'error');
    await commit();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(cubit.value.lines, hasLength(3));

    cubit.resume();
    final resumed = await answer(
      cubit,
      test: (state) => state.lines.length == 4,
    );
    expect(resumed.paused, isFalse);
    expect(resumed.lines.first.entry.message, 'an error while paused');
  });

  test('a search follows the index as it is written, and not while '
      'paused', () async {
    await seed();
    final cubit = cubitFor(const LogsQuery(text: 'quokka'));
    await answer(cubit, test: (state) => state.lines.length == 3);

    add('one more quokka line', type: 'route');
    await commit();
    await answer(cubit, test: (state) => state.lines.length == 4);

    cubit.pause();
    add('a quokka line while paused', type: 'route');
    await commit();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(cubit.value.lines, hasLength(4));
  });

  test('the URL changing changes what is listed', () async {
    await seed();
    final cubit = cubitFor(const LogsQuery());
    await answer(cubit, test: (state) => state.lines.length == 4);

    queries.value = const LogsQuery(types: {'route'}).applyToQueries(const {});
    final state = await answer(
      cubit,
      test: (state) => state.query.types.contains('route'),
    );
    expect(messages(state), ['route to the quokka page']);
  });

  test('pages: a page holds a hundred lines, and more pages show older '
      'ones', () async {
    for (var i = 0; i < 150; i++) {
      add('line $i', ago: Duration(seconds: 150 - i));
    }
    await commit();
    final first = await answer(cubitFor(const LogsQuery()));
    expect(first.lines, hasLength(LogsQuery.pageSize));
    expect(first.total, 150);
    expect(first.hasMore, isTrue);
    expect(first.lines.first.entry.message, 'line 149');

    final both = await answer(cubitFor(const LogsQuery(page: 2)));
    expect(both.lines, hasLength(150));
    expect(both.hasMore, isFalse);
  });

  group('copied and saved: the filtered lines, all of them', () {
    test('saving writes the lines the filters and the search take, in the '
        'order they are listed', () async {
      await seed();
      final saved = <(String, String, String)>[];
      final cubit = cubitFor(
        const LogsQuery(text: 'quokka', levels: {'error'}),
        save: (name, content, {required mimeType}) async {
          saved.add((name, content, mimeType));
          return 'the test';
        },
      );
      await answer(cubit);

      await cubit.export(LogsFormat.json);
      final (name, content, mimeType) = saved.single;
      expect(name, endsWith('.json'));
      expect(mimeType, 'application/json');
      final lines = (jsonDecode(content) as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(
        [for (final line in lines) line['message']],
        [
          'new sync error: the quokka queue',
          'old sync error: the quokka queue',
        ],
      );
      expect(lines.every((line) => line['level'] == 'error'), isTrue);

      await cubit.export(LogsFormat.text);
      final text = saved.last.$2;
      expect(saved.last.$1, endsWith('.txt'));
      expect(text, contains('new sync error: the quokka queue'));
      expect(text, contains('old sync error: the quokka queue'));
      expect(text, isNot(contains('route to the quokka page')));
      expect(text, isNot(contains('wombat')));
    });

    test('more than a page is saved whole', () async {
      for (var i = 0; i < 150; i++) {
        add('line $i', level: i.isEven ? 'error' : 'info');
      }
      await commit();
      final cubit = cubitFor(const LogsQuery(levels: {'error'}));
      await answer(cubit);
      expect(await cubit.everything(), hasLength(75));
    });

    test('copying puts them on the clipboard as text', () async {
      await seed();
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied =
                  (call.arguments as Map<Object?, Object?>)['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final cubit = cubitFor(const LogsQuery(types: {'route'}));
      await answer(cubit);

      await cubit.copyAll();
      expect(copied, contains('route to the quokka page'));
      expect(copied, isNot(contains('quokka queue')));
    });
  });
}
