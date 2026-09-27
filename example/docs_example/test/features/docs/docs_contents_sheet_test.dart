import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_search_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// A sheet is a route: `/docs/:slug/contents` opens the page's contents
/// over the page, whether by a tap (a push), a link or a refresh (its URL,
/// which brings the page beneath it); closing it — or the browser's back —
/// leaves the page, and nothing else.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  final page = DocsPageRoute(slug: 'quick-start');
  final sheet = DocsContentsSheetRoute(slug: 'quick-start');

  testWidgets('opened by its URL, the sheet lies over its page', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(
      tester,
      location: '/docs/quick-start/contents',
      screen: TestScreen.phone,
    );

    expect(app.location.path, '/docs/quick-start/contents');
    expect(app.coordinator.module.docsPath.stack, [page, sheet]);
    expect(find.byType(AppSheetLayout), findsOneWidget);
    expect(find.byType(DocsPageView, skipOffstage: false), findsOneWidget);

    // Closing it leaves the page.
    await tester.tap(find.byTooltip('Close'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1)); // the sheet slides away
    expect(app.location.path, '/docs/quick-start');
    expect(app.coordinator.module.docsPath.stack, [page]);
    expect(find.byType(AppSheetLayout), findsNothing);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets("the browser's back from the sheet's URL closes only the "
      'sheet', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(
      tester,
      location: '/docs/quick-start',
      screen: TestScreen.phone,
    );
    await tester.tap(find.byTooltip('Contents'));
    await app.settle(tester);
    expect(app.location.path, '/docs/quick-start/contents');
    expect(app.coordinator.module.docsPath.stack, [page, sheet]);

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/docs/quick-start'),
      ),
    );
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(app.location.path, '/docs/quick-start');
    expect(app.coordinator.module.docsPath.stack, [page]);
    expect(find.byType(AppSheetLayout), findsNothing);

    await app.close(tester);
  });

  testWidgets("another page picked in the sheet takes the sheet's place", (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(
      tester,
      location: '/docs/quick-start/contents',
      screen: TestScreen.phone,
    );

    final entry = find.descendant(
      of: find.byType(AppSheetLayout),
      matching: find.text('Database & Tables'),
    );
    await tester.ensureVisible(entry);
    await app.settle(tester);
    await tester.tap(entry);
    await app.settle(tester);

    expect(app.location.path, '/docs/database-tables');
    expect(app.coordinator.module.docsPath.stack, [
      page,
      DocsPageRoute(slug: 'database-tables'),
    ]);

    await app.close(tester);
  });

  testWidgets('going elsewhere in the docs with the sheet open puts the '
      "new place in the sheet's", (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(
      tester,
      location: '/docs/quick-start/contents',
      screen: TestScreen.phone,
    );

    await tester.tap(find.byTooltip('Search the docs'));
    await app.settle(tester);

    expect(app.location.path, '/docs/search');
    expect(app.coordinator.module.docsPath.stack, [
      page,
      isA<DocsSearchRoute>(),
    ]);
    // The sheet's history entry is replaced: back returns to the page.
    expect(
      app.coordinator.lastNavigationCommit!.historyIntent,
      NavigationHistoryIntent.replace,
    );

    await app.close(tester);
  });

  testWidgets('a sheet opened by its URL from another page comes after its '
      'page, and leaves nothing broken when the reader goes on', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    await app.pump(
      tester,
      location: '/docs/sync-engine',
      screen: TestScreen.narrow,
    );
    for (final location in [
      '/docs/quick-start/contents',
      '/docs/search?q=cursor',
    ]) {
      await TestApp.drive(
        tester,
        app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(location)),
      );
      await app.settle(tester);
      expect(app.location.toString(), location);
      expect(tester.takeException(), isNull, reason: location);
    }
    // A URL goes over what is on screen — zenrouter's navigate: the sheet
    // stays under the search, and back returns to it. Only the app's own
    // ways out of a sheet put the next place in its stead (above).
    expect(app.coordinator.module.docsPath.stack, [
      DocsPageRoute(slug: 'sync-engine'),
      page,
      sheet,
      isA<DocsSearchRoute>(),
    ]);

    await app.close(tester);
  });
}
