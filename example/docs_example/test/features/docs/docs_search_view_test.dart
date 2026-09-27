import 'package:docs_example/features/docs/views/docs_search_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:search_engine/search_engine.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// `/docs/search`: the search is the URL. Opened from a link, the page shows
/// that search; typing changes the URL in place — no history entry per
/// keystroke — and a hit opens its page at its section.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// What the app told the browser: each new URL, and whether it replaced
  /// the current history entry.
  List<(String, bool)> reported(WidgetTester tester) {
    final reports = <(String, bool)>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (call) async {
        if (call.method == 'routeInformationUpdated') {
          final arguments = call.arguments as Map<Object?, Object?>;
          reports.add((
            arguments['uri']! as String,
            arguments['replace'] as bool? ?? false,
          ));
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        null,
      ),
    );
    return reports;
  }

  testWidgets('opened at /docs/search?q=cursor&sort=recency, it shows that '
      'search; typing changes the URL in place', (tester) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    final reports = reported(tester);
    await app.pump(
      tester,
      location: '/docs/search?q=cursor&sort=recency',
      screen: TestScreen.phone,
    );

    expect(app.location.toString(), '/docs/search?q=cursor&sort=recency');
    final route =
        app.coordinator.module.docsPath.activeRoute! as DocsSearchRoute;
    expect(route.search.text, 'cursor');
    expect(route.search.sort, SearchSort.recency);
    expect(find.text('cursor'), findsOneWidget); // the field
    final sort = tester.widget<SegmentedButton<SearchSort>>(
      find.byType(SegmentedButton<SearchSort>),
    );
    expect(sort.selected, {SearchSort.recency});
    expect(find.textContaining(RegExp(r'^\d+ pages · ')), findsOneWidget);

    final depth = app.coordinator.module.docsPath.stack.length;
    reports.clear();
    await tester.enterText(find.byType(TextField), 'indexeddb');
    await app.settle(tester);

    expect(app.location.toString(), '/docs/search?q=indexeddb&sort=recency');
    expect(app.coordinator.module.docsPath.stack.length, depth);
    expect(
      identical(app.coordinator.module.docsPath.activeRoute, route),
      isTrue,
    );
    expect(reports.map((r) => r.$2), everyElement(isTrue));
    expect(find.textContaining(' › Users'), findsOneWidget);
    expect(find.text('1 page', findRichText: true), findsNothing);
    expect(find.textContaining(RegExp(r'^1 page · ')), findsOneWidget);

    // A hit opens its page at the heading it was found under.
    await tester.tap(find.textContaining(' › Users'));
    await app.settle(tester);
    expect(app.location.toString(), '/docs/sync-engine#users');

    await app.close(tester);
  });

  testWidgets('a sort chip changes the URL in place as well', (tester) async {
    final app = TestApp(bundle: bundle);
    await TestApp.drive(tester, app.docsIndex.start());
    await app.pump(tester, location: '/docs/search?q=cursor');

    await tester.tap(find.text('Newest first'));
    await app.settle(tester);
    expect(app.location.toString(), '/docs/search?q=cursor&sort=recency');

    await tester.tap(find.text('Best match'));
    await app.settle(tester);
    expect(app.location.toString(), '/docs/search?q=cursor');

    await app.close(tester);
  });
}
