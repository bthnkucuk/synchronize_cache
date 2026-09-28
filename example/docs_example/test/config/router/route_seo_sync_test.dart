import 'dart:async';

import 'package:docs_example/config/router/route_seo_sync.dart';
import 'package:docs_example/core/seo/meta_sink.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// Every meta written, in order.
final class RecordingMetaSink implements MetaSink {
  final written = <SeoMeta>[];

  @override
  void write(SeoMeta meta) => written.add(meta);

  List<String> get titles => [for (final meta in written) meta.title];
}

/// `RouteSeoSync` in the app: each navigation writes the title and the
/// description of the page on screen, once; a sheet or a dialog over the
/// page writes nothing; a search is re-titled as it is typed into.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const site = 'offline_first_sync_drift';

  testWidgets('the docs, the search palette and a URL nobody knows: one '
      'write per page, the right title and description each time', (
    tester,
  ) async {
    final sink = RecordingMetaSink();
    final app = TestApp(bundle: bundle, meta: sink);
    await app.pump(tester, location: '/docs/quick-start');

    // Until the docs' list of pages is read, a page of the docs reads as
    // the documentation; then as itself.
    expect(sink.titles, ['Documentation · $site', 'Quick Start · $site']);
    expect(
      sink.written.last.description,
      startsWith('Install offline_first_sync_drift'),
    );
    expect(sink.written.last.canonical, Uri(path: '/docs/quick-start'));
    expect(sink.written.last.robots, isNull);

    var seen = sink.written.length;
    List<String> since() {
      final titles = sink.titles.sublist(seen);
      seen = sink.written.length;
      return titles;
    }

    Future<void> open(String url) async {
      await TestApp.drive(
        tester,
        app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(url)),
      );
      await app.settle(tester);
    }

    await open('/docs');
    expect(since(), ['Documentation · $site']);

    await open('/docs/conflict-resolution');
    expect(since(), ['Conflict Resolution · $site']);
    expect(
      sink.written.last.description,
      startsWith('Conflicts are inevitable in offline-first systems.'),
    );

    // Reading down the page moves its anchor in the URL: not a new page.
    final page = app.coordinator.module.docsPath.activeRoute! as DocsPageRoute;
    page.showAnchor(app.coordinator, 'how-conflicts-happen');
    await app.settle(tester);
    expect(app.location.fragment, 'how-conflicts-happen');
    expect(since(), isEmpty);

    // A sheet over the page leaves the page's title as it was — opened and
    // closed.
    await open('/docs/conflict-resolution/contents');
    expect(app.location.path, '/docs/conflict-resolution/contents');
    expect(since(), isEmpty);
    await open('/docs/conflict-resolution');
    await tester.pump(const Duration(seconds: 1));
    expect(since(), isEmpty);

    // The palette is a page of its own, re-titled as it is typed into.
    await open('/search?q=cursor');
    expect(since(), ['Search: cursor · $site']);
    expect(sink.written.last.robots, 'noindex');
    expect(sink.written.last.canonical, isNull);

    final palette = app.coordinator.root.activeRoute! as SearchRoute;
    palette.setSearch(app.coordinator, const DocsSearchQuery(text: 'outbox'));
    await app.settle(tester);
    expect(app.location.queryParameters['q'], 'outbox');
    expect(since(), ['Search: outbox · $site']);

    // Closed, it leaves the page it was over — and its title.
    await open('/docs/conflict-resolution');
    await tester.pump(const Duration(seconds: 1));
    expect(since(), ['Conflict Resolution · $site']);
    expect(sink.written.last.robots, isNull);

    await open('/nowhere/at/all');
    expect(since(), ['Page not found · $site']);
    expect(sink.written.last.robots, 'noindex');

    await open('/');
    expect(since(), ['$site — offline-first sync for Dart & Flutter']);

    await app.close(tester);
  });

  testWidgets("the demo: a tab's title, a sheet over it that keeps it, and "
      'the next tab', (tester) async {
    final sink = RecordingMetaSink();
    final app = TestApp(bundle: bundle, meta: sink, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    expect(sink.titles.last, 'Todos · Demo · $site');
    final seen = sink.written.length;

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/new'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos/new');
    expect(sink.written.length, seen);

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/app/notes')),
    );
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(sink.titles.sublist(seen), ['Notes · Demo · $site']);

    await app.close(tester);
  });

  testWidgets('a visitor sent to the sign-in reads its title, not the '
      "title of the page they asked for", (tester) async {
    final sink = RecordingMetaSink();
    final app = TestApp(bundle: bundle, meta: sink);
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);
    expect(app.location.path, '/app/sign-in');
    expect(sink.titles, isNot(contains('Notes · Demo · $site')));
    expect(sink.titles.last, 'Sign in · Demo · $site');
    await app.close(tester);
  });

  testWidgets("in a browser a navigation's write waits for the frame that "
      'reports its URL, and one task more', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/docs');

    final sink = RecordingMetaSink();
    final titles = <String>[];
    final browser = RouteSeoSync(
      coordinator: app.coordinator,
      sink: sink,
      writeTitle: titles.add,
      afterFrame: true,
    )..start();
    addTearDown(browser.dispose);

    // The page the browser loaded: at once.
    expect(titles, ['Documentation · $site']);
    expect(sink.titles, titles);

    // Frames run, and no time passes — no timer fires — until the last pump.
    Future<void> frames() async {
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
    }

    // Two navigations before the write: the page on screen when it happens
    // is written, once, after the frame and the task after it.
    unawaited(app.coordinator.navigate(DocsPageRoute(slug: 'testing')));
    unawaited(app.coordinator.navigate(DocsPageRoute(slug: 'migration')));
    await frames();
    expect(app.location.path, '/docs/migration');
    expect(titles, ['Documentation · $site']);
    await tester.pump(Duration.zero);
    expect(titles, [
      'Documentation · $site',
      'Migrations and Schema Evolution · $site',
    ]);
    expect(browser.written?.title, 'Migrations and Schema Evolution · $site');

    // The palette, then a search typed into it: each a new URL, each after
    // its frame.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/search?q=cursor'),
      ),
    );
    await app.settle(tester);
    expect(titles.last, 'Search: cursor · $site');
    final palette = app.coordinator.root.activeRoute! as SearchRoute;
    palette.setSearch(app.coordinator, const DocsSearchQuery(text: 'outbox'));
    await frames();
    expect(titles.last, 'Search: cursor · $site');
    await tester.pump(Duration.zero);
    expect(titles.last, 'Search: outbox · $site');

    // A query merged into it by a navigation — zenrouter's onUpdate, which
    // tells before the navigation commits — waits for the navigation's
    // frame like any other.
    unawaited(
      app.coordinator.navigate(
        SearchRoute.withSearch(const DocsSearchQuery(text: 'drift')),
      ),
    );
    await frames();
    expect(palette.search.text, 'drift');
    expect(titles.last, 'Search: outbox · $site');
    await tester.pump(Duration.zero);
    expect(titles.last, 'Search: drift · $site');

    await app.close(tester);
  });

  testWidgets('in a browser the docs\' list of pages arriving re-titles the '
      'page at once, with no frame — a tab in the background draws none', (
    tester,
  ) async {
    final gate = Completer<void>();
    final app = TestApp(
      bundle: bundle,
      docsSource: _GatedManifest(AssetDocsSource(bundle: bundle), gate.future),
    );
    await app.pump(tester, location: '/docs/quick-start');

    final titles = <String>[];
    final browser = RouteSeoSync(
      coordinator: app.coordinator,
      sink: const NoopMetaSink(),
      writeTitle: titles.add,
      afterFrame: true,
    )..start();
    addTearDown(browser.dispose);
    expect(titles, ['Documentation · $site']);

    gate.complete();
    for (var i = 0; i < 5; i++) {
      await Future<void>.value();
    }
    expect(titles, ['Documentation · $site', 'Quick Start · $site']);

    await app.close(tester);
  });

  testWidgets("the document's title goes through SystemChrome, as Flutter's "
      'Title widget sets it — with the paper color for the theme', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    setDocumentTitle('Quick Start · $site');
    await tester.pump();

    expect(calls, hasLength(1));
    expect(
      calls.single.method,
      'SystemChrome.setApplicationSwitcherDescription',
    );
    expect(calls.single.arguments, {
      'label': 'Quick Start · $site',
      'primaryColor': 0xFFF4EFE6,
    });
  });
}

/// The docs' pages at once, and their list only once [_open] completes.
final class _GatedManifest implements DocsSource {
  const new(this._inner, this._open);

  final DocsSource _inner;
  final Future<void> _open;

  @override
  String get origin => _inner.origin;

  @override
  Future<DocsManifest> manifest() async {
    await _open;
    return _inner.manifest();
  }

  @override
  Future<String> read(String slug) => _inner.read(slug);
}
