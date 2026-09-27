import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/data/docs_source.dart';
import 'package:docs_example/features/docs/model/doc_page.dart';
import 'package:docs_example/features/home/model/landing_content.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// `/`: what the family does, its three packages with a snippet each, and
/// the ways into the docs and the demo — on a phone and on a desktop.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  for (final screen in [TestScreen.phone, TestScreen.desktop]) {
    testWidgets('on a ${screen.name}: the pitch, the packages, and the '
        'ways in', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, screen: screen);

      expect(tester.takeException(), isNull);
      expect(
        find.text('OFFLINE-FIRST SYNC FOR DART & FLUTTER'),
        findsOneWidget,
      );
      expect(find.text('Quick start'), findsOneWidget);
      expect(find.text('Try the demo'), findsOneWidget);

      final page = find
          .descendant(
            of: find.byType(LandingView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Three packages, one idea'),
        600,
        scrollable: page,
      );
      for (final package in landingPackages) {
        await tester.scrollUntilVisible(
          find.text(package.name),
          300,
          scrollable: page,
        );
        expect(find.text(package.name), findsOneWidget);
      }
      expect(find.byType(AppCodeBlock), findsWidgets);
      expect(tester.takeException(), isNull);

      await app.close(tester);
    });
  }

  testWidgets('"Quick start" opens the first page of the docs', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, screen: TestScreen.phone);

    await tester.tap(find.text('Quick start'));
    await app.settle(tester);

    expect(app.location.path, '/docs/quick-start');
    await app.close(tester);
  });

  testWidgets('"Try the demo" opens the demo — at its sign-in, for a '
      'visitor', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, screen: TestScreen.phone);

    await tester.tap(find.text('Try the demo'));
    await app.settle(tester);

    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters['next'], '/app/todos');
    await app.close(tester);
  });

  test('every link of the landing page leads to a page and heading that '
      'exist', () async {
    final source = AssetDocsSource(bundle: DocsTestBundle.load());
    final manifest = await source.manifest();
    final links = [
      for (final feature in landingFeatures)
        if (feature.doc != null) feature.doc!,
      for (final package in landingPackages) package.doc,
    ];
    expect(links, isNotEmpty);
    for (final link in links) {
      final [slug, ...anchor] = link.split('#');
      expect(manifest[slug], isNotNull, reason: link);
      if (anchor.isEmpty) continue;
      final page = DocPage.parse(slug, await source.read(slug));
      expect(
        page.headings.map((h) => h.anchor),
        contains(anchor.single),
        reason: link,
      );
    }
  });
}
