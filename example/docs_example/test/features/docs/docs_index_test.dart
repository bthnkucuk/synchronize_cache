import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:docs_example/features/docs/data/docs_library.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/search/cubit/docs_search_cubit.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:search_engine/search_engine.dart';
import 'package:talker/talker.dart';

import '../../helpers/docs_bundle.dart';

/// The docs search over the real pages: the `docs` table of an in-memory
/// device database, the engine indexing every page's whole body through
/// the `content` callback, and a hit that links to its page and section.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  late DeviceDatabase db;
  setUp(() => db = DeviceDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<DocsIndex> started(DocsSource source) async {
    final index = DocsIndex(db: db, library: DocsLibrary(source));
    addTearDown(index.close);
    await index.start();
    return index;
  }

  test('indexes every page, and finds one by a word deep in its body; the '
      'hit links to the section the word is in', () async {
    final index = await started(AssetDocsSource(bundle: bundle));

    expect(index.value.phase, DocsIndexPhase.ready);
    expect(index.value.pages, 18);
    expect(index.value.written, 18);
    expect(await db.select(db.docs).get(), hasLength(18));

    // "Flushing" is in the last fifth of the sync engine's page, in no
    // title or first paragraph: only the body can have found it. (It used
    // to be "IndexedDB", which another page now names too.)
    final results = await index.search('flushing');
    expect(results.hits.map((hit) => hit.id), ['sync-engine']);
    final hit = results.hits.single;
    // The snippet marks the word where it was found.
    expect(
      hit.snippet.where((s) => s.isMatch).map((s) => s.text.toLowerCase()),
      contains('flushing'),
    );

    final library = DocsLibrary(AssetDocsSource(bundle: bundle));
    final page = await library.page(hit.id);
    final anchor = page.anchorOfSnippet(hit.plainSnippet);
    expect(anchor, 'users');
    expect(
      DocsPageRoute(slug: hit.id, anchor: anchor).toUri().toString(),
      '/docs/sync-engine#users',
    );

    // Typed with a dotless ı, as a Turkish keyboard would: the same page.
    expect((await index.search('flushıng')).hits.map((hit) => hit.id), [
      'sync-engine',
    ]);

    final searchTook = (await index.search('conflict resolution')).took;
    debugPrint(
      'Docs index: ${index.value.pages} pages, first index in '
      '${index.value.took!.inMilliseconds} ms; "conflict resolution" in '
      '${searchTook.inMicroseconds / 1000} ms',
    );
  });

  test('a page that changed is written and indexed again; a page that is '
      'gone leaves the index', () async {
    final first = await started(AssetDocsSource(bundle: bundle));
    expect((await first.search('quokka')).hits, isEmpty);
    await first.close();
    // The log from here on: what /logs shows.
    final talker = Talker(settings: TalkerSettings(useConsoleLogs: false));
    GetIt.instance.registerSingleton<Talker>(talker);
    addTearDown(() => GetIt.instance.unregister<Talker>());

    final edited = _EditedSource(
      AssetDocsSource(bundle: bundle),
      slug: 'testing',
      addition: '\n## Wildlife\n\nThe tests are as cheerful as a quokka.\n',
      removed: 'troubleshooting',
    );
    final again = await started(edited);

    expect(again.value.pages, 17);
    expect(again.value.written, 1);
    final hits = (await again.search('quokka')).hits;
    expect(hits.map((hit) => hit.id), ['testing']);
    expect((await again.search('compression')).hits, isEmpty);
    expect(await db.select(db.docs).get(), hasLength(17));

    // One of each, in the singular (QA 2026-09-28 #12).
    final lines = [for (final line in talker.history) line.message ?? ''];
    expect(
      lines,
      contains(startsWith('1 page new or changed, 1 gone: testing')),
    );
    expect(lines, contains(startsWith('Searched "quokka": 1 hit in')));
    expect(
      lines,
      everyElement(isNot(matches(RegExp(r'\b1 (?!ms\b)[a-z]+s\b')))),
    );
  });

  test('the search palette answers the search in its URL, each hit with its '
      'section', () async {
    await started(AssetDocsSource(bundle: bundle));
    final library = DocsLibrary(AssetDocsSource(bundle: bundle));
    final index = DocsIndex(db: db, library: library);
    addTearDown(index.close);
    await index.start();
    final route = SearchRoute.withSearch(
      const DocsSearchQuery(text: 'flushing', sort: SearchSort.recency),
    );
    final cubit = DocsSearchCubit(
      queries: route.queryNotifier,
      index: index,
      library: library,
      debounce: Duration.zero,
    );
    addTearDown(cubit.close);

    final answered = await _answered(cubit);
    expect(answered.query.text, 'flushing');
    expect(answered.query.sort, SearchSort.recency);
    expect(answered.hits.single.slug, 'sync-engine');
    expect(answered.hits.single.anchor, 'users');
    expect(answered.hits.single.section, 'Users');

    // The URL changes — typing — and the answer follows it.
    route.queryNotifier.value = const DocsSearchQuery(text: 'quokka')
        .applyToQueries(route.queries);
    final next = await _answered(cubit, text: 'quokka');
    expect(next.hits, isEmpty);
  });
}

/// The first state of [cubit] that answers [text] (or its current search).
Future<DocsSearchState> _answered(DocsSearchCubit cubit, {String? text}) async {
  for (var i = 0; i < 500; i++) {
    final state = cubit.value;
    final results = state.results;
    if (results != null &&
        results.query == state.query &&
        (text == null || state.query.text == text)) {
      return state;
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('No answer: ${cubit.value.query}');
}

/// The pages with one of them changed — and its hash with it — and one
/// removed from the manifest.
final class _EditedSource implements DocsSource {
  new(
    this._inner, {
    required this.slug,
    required this.addition,
    required this.removed,
  });

  final DocsSource _inner;
  final String slug;
  final String addition;
  final String removed;

  @override
  String get origin => 'edited ${_inner.origin}';

  @override
  Future<DocsManifest> manifest() async {
    final manifest = await _inner.manifest();
    return DocsManifest([
      for (final page in manifest.pages)
        if (page.slug == slug)
          DocsManifestEntry(
            slug: page.slug,
            title: page.title,
            label: page.label,
            group: page.group,
            order: page.order,
            hash: 'changed',
          )
        else if (page.slug != removed)
          page,
    ]);
  }

  @override
  Future<String> read(String slug) async {
    final page = await _inner.read(slug);
    return slug == this.slug ? '$page$addition' : page;
  }
}
