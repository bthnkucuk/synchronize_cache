import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/docs/views/docs_contents_sheet_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/test_coordinator.dart';

/// `DocsContentsSheetRoute` on its own — ire's sheet route shape: a
/// `RouteTransition` onto the design's sheet page under the sheet's name,
/// over its parent page, on the parent's stack, and a deep link that brings
/// the page when the sheet is opened from its URL.
void main() {
  final sheet = DocsContentsSheetRoute(slug: 'quick-start');

  test('is a sheet over its page, on the page\'s stack', () {
    expect(sheet, isA<RouteSheet>());
    expect(sheet.parent, DocsPageRoute(slug: 'quick-start'));
    // Opened from its URL, it brings its page beneath it.
    expect(sheet.deeplinkStrategy, DeeplinkStrategy.custom);
    expect(sheet.layout, DocsLayout);
    expect(sheet.toUri().toString(), '/docs/quick-start/contents');
  });

  test('its slug is its identity', () {
    expect(sheet, DocsContentsSheetRoute(slug: 'quick-start'));
    expect(sheet, isNot(DocsContentsSheetRoute(slug: 'testing')));
  });

  testWidgets('is presented as the design\'s sheet page, named for the '
      'log', (tester) async {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    late Page<void> page;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          page = sheet
              .transition<DocsContentsSheetRoute>(coordinator)
              .pageBuilder(context, ValueKey(sheet), const SizedBox());
          return const SizedBox();
        },
      ),
    );
    expect(page, isA<AppSheetPage<void>>());
    expect(page.name, 'DocsContentsSheet');
  });

  test('closed, it leaves its parent\'s URL in place of its own: the '
      'history entry is replaced', () {
    final coordinator = TestCoordinator();
    addTearDown(coordinator.dispose);
    DocsContentsSheetRoute(slug: 'x').onDidPop(null, coordinator);
    expect(coordinator.consumeHistoryIntent(), NavigationHistoryIntent.replace);
  });
}
