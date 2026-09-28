import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/search/cubit/search_cubit.dart';
import 'package:docs_example/features/search/cubit/search_field_cubit.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/search_harness.dart';
import '../../helpers/test_database.dart';

/// The search tab's cubits against a real index, the route's query
/// parameters played by a [ValueNotifier]: the search cubit reads the URL
/// and never writes it; the field writes it, and follows it.
void main() {
  late AppDatabase db;
  late AppSearch search;
  late ValueNotifier<Map<String, String>> queries;

  setUp(() async {
    db = createTestDatabase();
    search = createTestSearch(db);
    queries = ValueNotifier(const {});
    for (var i = 0; i < 45; i++) {
      await db
          .into(db.quotes)
          .insert(
            QuotesCompanion.insert(
              id: 'q$i',
              author: 'Ian Doyle',
              body: 'lantern number $i',
              updatedAt: DateTime.utc(2026),
            ),
          );
    }
    for (final (id, channel) in [('m1', 'destek'), ('m2', 'genel')]) {
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: id,
              sender: 'Ayşe',
              body: 'sunucu in #$channel',
              channel: channel,
              updatedAt: DateTime.utc(2026),
            ),
          );
    }
    await search.start(userId: testUser);
    await search.indexNow();
  });

  tearDown(() async {
    queries.dispose();
    search.dispose();
    await db.close();
  });

  /// Waits until [cubit] says what [done] waits for.
  Future<AppSearchState> until(
    SearchCubit cubit,
    bool Function(AppSearchState state) done,
  ) async {
    for (var i = 0; i < 200; i++) {
      if (done(cubit.value)) return cubit.value;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('never came: ${cubit.value.query} → ${cubit.value.results?.total}');
  }

  void go(AppSearchQuery next) =>
      queries.value = next.applyToQueries(queries.value);

  test('it answers the search the URL describes, as the URL changes, and '
      'never writes the URL itself', () async {
    queries.value = const {'q': 'lantern'};
    final written = queries.value;
    final cubit = SearchCubit(queries: queries, search: search);
    addTearDown(cubit.close);

    var state = await until(cubit, (s) => s.results?.total == 45);
    expect(state.results!.shown, 20);
    expect(identical(queries.value, written), isTrue);

    go(state.query.copyWith(text: 'sunucu'));
    state = await until(
      cubit,
      (s) => !s.searching && s.results?.query.text == 'sunucu',
    );
    expect(state.results!.total, 2);

    go(state.query.toggleScope('destek'));
    state = await until(cubit, (s) => s.results?.total == 1);
    expect(state.results!.hits.single.id, 'm1');
  });

  test('page=N in the URL is how many pages are on screen: more are '
      'fetched, fewer dropped', () async {
    queries.value = const {'q': 'lantern', 'page': '3'};
    final cubit = SearchCubit(queries: queries, search: search);
    addTearDown(cubit.close);

    var state = await until(
      cubit,
      (s) => s.results?.pages == 3 && !s.loadingMore,
    );
    expect(state.results!.shown, 45);
    expect(state.results!.hasMore, isFalse);

    go(state.query.copyWith(page: 1));
    state = await until(cubit, (s) => s.results?.pages == 1);
    expect(state.results!.shown, 20);
  });

  test('the channels are the index\'s, and change with it', () async {
    final cubit = SearchCubit(queries: queries, search: search);
    addTearDown(cubit.close);

    await until(cubit, (s) => s.channels.length == 2);
    expect(cubit.value.channels, ['destek', 'genel']);

    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'm3',
            sender: 'Can',
            body: 'yeni kanal',
            channel: 'random',
            updatedAt: DateTime.utc(2026),
          ),
        );
    await search.indexNow();
    await until(cubit, (s) => s.channels.length == 3);
  });

  test('the field writes what is typed to the URL, a finished tag as a '
      'channel, and shows what the URL says', () async {
    final written = <AppSearchQuery>[];
    final field = SearchFieldCubit(
      queries: queries,
      write: (next) {
        written.add(next);
        queries.value = next.applyToQueries(queries.value);
      },
      channels: () => const ['destek', 'genel'],
    );
    addTearDown(field.close);

    field.controller.text = 'sunucu';
    expect(queries.value, {'q': 'sunucu'});
    expect(field.value, 'sunucu');

    field.controller.text = '#destek sunucu';
    expect(queries.value, {'q': 'sunucu', 'scopes': 'destek'});
    expect(field.controller.text, 'sunucu');

    field.controller.text = 'sunucu #genel';
    expect(queries.value['scopes'], 'destek', reason: 'not finished yet');
    field.submitted();
    expect(queries.value, {'q': 'sunucu', 'scopes': 'destek,genel'});
    expect(field.controller.text, 'sunucu');

    // The browser's back, a link: the field shows the URL's text.
    written.clear();
    queries.value = const {'q': 'lantern'};
    expect(field.controller.text, 'lantern');
    expect(field.value, 'lantern');
    expect(written, isEmpty, reason: 'following the URL writes nothing');

    field.clear();
    expect(queries.value, isEmpty);
  });

  test('closed, the cubits let the URL go', () async {
    final cubit = SearchCubit(queries: queries, search: search);
    final field = SearchFieldCubit(
      queries: queries,
      write: (_) {},
      channels: () => const [],
    );
    await cubit.close();
    await field.close();
    // Nobody listens any more: a change of the URL is nobody's business.
    queries.value = const {'q': 'lantern'};
    expect(cubit.value.query.text, isEmpty);
    // ignore: invalid_use_of_protected_member
    expect(queries.hasListeners, isFalse);
  });
}
