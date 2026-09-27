import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/docs/views/docs_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/test_coordinator.dart';

/// `DocsPageRoute` and its anchor: the URL's fragment, carried by zenrouter
/// itself — the manifest's `location(fragment:)`, the binding's
/// `match.uri.fragment`, `onUpdate` for another heading of the same page,
/// and `markNeedRebuild(historyIntent: replace)` when the reader moves.
void main() {
  test('/docs/x#a parses to the page with the anchor a', () async {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    final route = await coordinator.parseRouteFromUri(
      Uri.parse('/docs/sync-engine#users'),
    );
    expect(
      route,
      isA<DocsPageRoute>()
          .having((r) => r.slug, 'slug', 'sync-engine')
          .having((r) => r.anchor.value?.id, 'anchor', 'users'),
    );
  });

  test('toUri says the anchor after a #, and has no # without one', () {
    final at = DocsPageRoute(slug: 'sync-engine', anchor: 'users').toUri();
    expect(at.toString(), '/docs/sync-engine#users');
    expect(at.fragment, 'users');
    final plain = DocsPageRoute(slug: 'sync-engine').toUri();
    expect(plain.toString(), '/docs/sync-engine');
    expect(plain.hasFragment, isFalse);
    expect(DocsPageRoute(slug: 'x', anchor: '').toUri().hasFragment, isFalse);
  });

  test('the anchor is not its identity: two headings of a page are one '
      'route', () {
    expect(
      DocsPageRoute(slug: 'x', anchor: 'a'),
      DocsPageRoute(slug: 'x', anchor: 'b'),
    );
    expect(DocsPageRoute(slug: 'x'), isNot(DocsPageRoute(slug: 'y')));
  });

  test('onUpdate carries the new anchor over — as a new request, so the '
      'same heading asked for again scrolls again', () {
    final shown = DocsPageRoute(slug: 'x', anchor: 'a');
    final first = shown.anchor.value;

    shown.onUpdate(DocsPageRoute(slug: 'x', anchor: 'b'));
    expect(shown.anchor.value?.id, 'b');

    final second = shown.anchor.value;
    shown.onUpdate(DocsPageRoute(slug: 'x', anchor: 'b'));
    expect(shown.anchor.value?.id, 'b');
    expect(identical(shown.anchor.value, second), isFalse);
    expect(identical(first, second), isFalse);

    shown.onUpdate(DocsPageRoute(slug: 'x'));
    expect(shown.anchor.value, isNull);
    expect(shown.toUri().hasFragment, isFalse);
  });

  test('showAnchor puts the heading in the URL with a replace: reading down '
      'a page adds no history entry', () {
    final coordinator = TestCoordinator();
    addTearDown(coordinator.dispose);
    final route = DocsPageRoute(slug: 'x');

    route.showAnchor(coordinator, 'deep');

    expect(route.anchor.value?.id, 'deep');
    expect(route.toUri().toString(), '/docs/x#deep');
    expect(coordinator.rebuilds, [NavigationHistoryIntent.replace]);
    expect(coordinator.navigated, isEmpty);
  });

  test('lives on the docs stack', () {
    expect(DocsPageRoute(slug: 'x').layout, DocsLayout);
  });
}
