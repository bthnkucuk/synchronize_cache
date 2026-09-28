import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/search/views/search_item_sheet_view.dart';
import 'package:docs_example/features/search/views/search_tab_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_delete_dialog_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todo_edit_sheet_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The routing fixes of the review (zenrouter_usage.md §5.2 A):
/// - A1: a URL that needed a sign-in comes back after it the way the URL
///   would have opened — a tab with the window around it, a sheet or a
///   dialog over the tab it belongs to — and back leaves it the way it
///   would have;
/// - A2: the destructive `/app/users/:id/forget` only for the signed-in
///   user;
/// - A4: a 404 is not a place a section comes back to;
/// - A5: a page's back goes through the coordinator (the item tabs'
///   headers — here once more, after a sign-in).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// Signed out at [url]: the sign-in, with the way back; then alice signs
  /// in.
  Future<TestApp> signInAt(WidgetTester tester, String url) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: url);
    expect(app.location.path, '/app/sign-in');
    expect(app.location.queryParameters['next'], url);

    await TestApp.drive(tester, app.session.signIn('alice'));
    await app.settle(tester);
    return app;
  }

  group('A1: after the sign-in, ?next= opens what its URL opens', () {
    /// Each URL, what lies over the window then, the tab beneath, and
    /// where back goes from there.
    final cases = <(String, List<AppRoute>, AppRoute, String)>[
      ('/app/todos/42', [], TodoDetailRoute(id: '42'), '/app/todos'),
      ('/app/lab/sync', [], SyncLabRoute(), '/app/lab'),
      ('/app/users/new', [AnotherUserSheetRoute()], TodosTab(), '/app/todos'),
      (
        '/app/todos/42/edit',
        [TodoEditSheetRoute(id: '42')],
        TodoDetailRoute(id: '42'),
        '/app/todos/42',
      ),
      (
        '/app/todos/42/delete',
        [TodoDeleteDialogRoute(id: '42')],
        TodoDetailRoute(id: '42'),
        '/app/todos/42',
      ),
      (
        '/app/users/alice/forget',
        [ForgetUserDialogRoute(userId: 'alice')],
        TodosTab(),
        '/app/todos',
      ),
      (
        '/app/search/items/quotes/q1',
        [SearchItemSheetRoute(kind: 'quotes', id: 'q1')],
        SearchTab(),
        '/app/search',
      ),
    ];

    for (final (url, over, tab, back) in cases) {
      testWidgets('$url: the window, its tab and what lies over it; back '
          'goes to $back', (tester) async {
        final app = await signInAt(tester, url);

        expect(tester.takeException(), isNull);
        expect(app.location.path, url);
        expect(app.coordinator.module.demoPath.stack, [
          isA<DemoTabsLayout>(),
          ...over,
        ]);
        expect(app.coordinator.module.demoTabs.activeRoute, tab);

        if (over.isEmpty) {
          // An item tab: its header's back, through the coordinator.
          final section = (tab as DemoTab).section.label.toLowerCase();
          await tester.tap(find.byTooltip('Back to $section'));
        } else {
          await TestApp.drive(tester, app.coordinator.tryPop());
        }
        await app.settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(app.location.path, back);
        expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);

        await app.close(tester);
      });
    }

    testWidgets('a search comes back with its query', (tester) async {
      final app = await signInAt(tester, '/app/search?q=harbour&kinds=notes');

      expect(app.location.path, '/app/search');
      expect(app.location.queryParameters, {'q': 'harbour', 'kinds': 'notes'});
      expect(app.coordinator.module.demoTabs.activeRoute, isA<SearchTab>());

      await app.close(tester);
    });

    testWidgets('the sign-in gives its place in the history to where it '
        'led: back does not return to it', (tester) async {
      final app = await signInAt(tester, '/app/users/new');

      expect(
        app.coordinator.lastNavigationCommit!.historyIntent,
        NavigationHistoryIntent.replace,
      );

      await app.close(tester);
    });
  });

  group('A2: /app/users/:id/forget is only for the signed-in user', () {
    testWidgets('opened for somebody else, it goes to the first tab and '
        'asks nothing', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/users/bob/forget');

      expect(app.location.path, '/app/todos');
      expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
      expect(find.byType(ForgetUserDialogView), findsNothing);

      // A link while the app is open: the same.
      await TestApp.drive(
        tester,
        app.coordinator.routerDelegate.setNewRoutePath(
          Uri.parse('/app/users/bob/forget'),
        ),
      );
      await app.settle(tester);
      expect(app.location.path, '/app/todos');
      expect(find.byType(ForgetUserDialogView), findsNothing);

      await app.close(tester);
    });

    testWidgets('after a sign-in as somebody else, the link asks nothing '
        'either', (tester) async {
      final app = await signInAt(tester, '/app/users/bob/forget');

      expect(app.location.path, '/app/todos');
      expect(find.byType(ForgetUserDialogView), findsNothing);

      await app.close(tester);
    });

    testWidgets('for the signed-in user it asks, as before', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/users/alice/forget');

      expect(app.location.path, '/app/users/alice/forget');
      expect(find.byType(ForgetUserDialogView), findsOneWidget);

      await app.close(tester);
    });
  });

  testWidgets('A4: a section left on a 404 opens at its start again', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/nowhere');
    expect(app.coordinator.activePath.activeRoute, isA<NotFoundRoute>());

    await TestApp.drive(tester, app.coordinator.openSection(AppSection.docs));
    await app.settle(tester);
    expect(app.location.path, '/docs');

    await TestApp.drive(tester, app.coordinator.openSection(AppSection.home));
    await app.settle(tester);
    expect(app.location.path, '/');
    expect(app.coordinator.activePath.activeRoute, isA<LandingRoute>());

    await app.close(tester);
  });

  testWidgets('A5: the lab page header goes back through the coordinator, '
      'its tab staying open', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/lab/sync');

    await tester.tap(find.byTooltip('Back to lab'));
    await app.settle(tester);
    expect(app.location.path, '/app/lab');
    expect(app.coordinator.module.demoTabs.activeRoute, isA<LabTab>());
    expect(app.coordinator.module.demoTabs.opened, [SyncLabRoute()]);

    await app.close(tester);
  });
}
