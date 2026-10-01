import 'dart:io';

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

  for (final screen in [TestScreen.phone, TestScreen.desktop]) {
    testWidgets('on a ${screen.name}: the two sync diagrams are together in '
        'the hero — the single client above the multi-client, one gap '
        'apart', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, screen: screen);

      final diagrams = find.descendant(
        of: find.byType(LandingView),
        matching: find.byType(AppSyncDiagram),
      );
      expect(diagrams, findsNWidgets(2));
      expect(
        [
          for (final e in diagrams.evaluate())
            (e.widget as AppSyncDiagram).scene,
        ],
        [AppSyncScene.single, AppSyncScene.multi],
      );
      final single = tester.getRect(diagrams.at(0));
      final multi = tester.getRect(diagrams.at(1));
      expect(multi.top - single.bottom, AppTokens.spaceLg);
      expect(multi.left, single.left);
      expect(multi.width, single.width);
      // Siblings in one column: the same group, in the same section.
      Finder column(Finder diagram) =>
          find.ancestor(of: diagram, matching: find.byType(Column)).first;
      expect(
        tester.element(column(diagrams.at(0))),
        same(tester.element(column(diagrams.at(1)))),
      );
      // The hero's: above the first section after it.
      final page = find
          .descendant(
            of: find.byType(LandingView),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('Offline first, in every part'),
        300,
        scrollable: page,
      );
      expect(
        tester.getRect(diagrams.at(1)).bottom,
        lessThan(tester.getRect(find.text('Offline first, in every part')).top),
      );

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

  test('every package card names the version its pubspec has, and the quick '
      "start's pubspec asks for those versions", () {
    String versionOf(String package) =>
        RegExp(r'^version: (\S+)$', multiLine: true)
            .firstMatch(
              File('../../packages/$package/pubspec.yaml').readAsStringSync(),
            )!
            .group(1)!;
    final rest = versionOf('offline_first_sync_drift_rest');

    for (final package in landingPackages) {
      expect(package.version, versionOf(package.name), reason: package.name);
    }
    final core = landingPackages.singleWhere(
      (package) => package.name == 'offline_first_sync_drift',
    );
    expect(core.companion, startsWith('offline_first_sync_drift_rest $rest '));
    final (_, _, pubspec) = landingQuickStart.first;
    expect(pubspec, contains('offline_first_sync_drift: ^${core.version}\n'));
    expect(pubspec, contains('offline_first_sync_drift_rest: ^$rest\n'));
  });
}
