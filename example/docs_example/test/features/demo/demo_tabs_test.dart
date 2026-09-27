import 'dart:async';

import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/model/demo_feature.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/coming_next_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/views/sync_lab_view.dart';
import 'package:docs_example/features/lab/views/users_lab_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:docs_example/features/shell/views/site_shell_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The demo's tabs live inside the site's frame — built by its layout route,
/// one `Scaffold`, one app bar — at every width, and keep their state while
/// another is on screen.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder tabPage(DemoFeature feature) => find.byWidgetPredicate(
    (widget) => widget is ComingNextView && widget.feature == feature,
    skipOffstage: false,
  );

  for (final screen in [TestScreen.phone, TestScreen.desktop]) {
    testWidgets('/app/todos opens on a ${screen.name} with one shell and '
        'its tabs inside it', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos', screen: screen);

      expect(tester.takeException(), isNull);
      expect(app.location.path, '/app/todos');
      expect(find.byType(SiteShellView), findsOneWidget);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget);
      for (final label in ['Todos', 'Notes', 'Search', 'Lab', 'Sync log']) {
        expect(find.widgetWithText(ChoiceChip, label), findsOneWidget);
      }
      // The masthead carries the sync status and the user.
      expect(find.byType(AppStatusPill), findsOneWidget);
      expect(find.byTooltip('Signed in as alice'), findsOneWidget);
      expect(tabPage(DemoFeature.todos), findsOneWidget);

      await app.close(tester);
    });
  }

  testWidgets('a tab keeps its state while another is on screen, and the '
      'URL follows the tabs', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);
    ScrollableState todosList() => tester.state(
      find
          .descendant(
            of: tabPage(DemoFeature.todos),
            matching: find.byType(Scrollable),
            skipOffstage: false,
          )
          .first,
    );
    final before = todosList();

    await tester.tap(find.widgetWithText(ChoiceChip, 'Notes'));
    await app.settle(tester);
    expect(app.location.path, '/app/notes');
    expect(app.coordinator.module.demoTabs.activeIndex, 1);
    expect(tabPage(DemoFeature.notes), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Todos'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(identical(todosList(), before), isTrue);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('a todo opened by its URL lies over the todos tab, and back '
      'returns to it', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/42', screen: TestScreen.phone);

    expect(tester.takeException(), isNull);
    expect(app.location.path, '/app/todos/42');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoDetailRoute(id: '42'),
    ]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);
    expect(tabPage(DemoFeature.todo), findsOneWidget);
    expect(find.byType(AppBar), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);

    await app.close(tester);
  });

  testWidgets('a tab opened from a todo closes the todo; back brings it '
      'back over its tab', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos/42', screen: TestScreen.phone);

    // Only a URL opens a tab over a page — the strip of tabs is under it:
    // a link, the browser's back or forward.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/app/notes')),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/notes');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.activeIndex, 1);

    // The browser's back.
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/42'),
      ),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos/42');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoDetailRoute(id: '42'),
    ]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);

    await app.close(tester);
  });

  testWidgets("the browser's back from a todo pushed over its tab closes the "
      'todo: the tabs come back in its place, not above it', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);

    unawaited(app.coordinator.push(TodoDetailRoute(id: '42')));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/42');

    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(Uri.parse('/app/todos')),
    );
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(tabPage(DemoFeature.todo), findsNothing);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('pushed in the app, a todo lies over the tab on screen: the '
      'page below stays what it was', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes', screen: TestScreen.phone);

    unawaited(app.coordinator.push(TodoDetailRoute(id: '42')));
    await app.settle(tester);
    expect(app.location.path, '/app/todos/42');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      TodoDetailRoute(id: '42'),
    ]);
    expect(app.coordinator.module.demoTabs.activeIndex, 1);

    await tester.tap(find.byTooltip('Back'));
    await app.settle(tester);
    expect(app.location.path, '/app/notes');

    await app.close(tester);
  });

  testWidgets("a second tap on the demo's destination, with a todo open, "
      'shows the first tab and closes the todo', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes/7', screen: TestScreen.phone);
    expect(app.coordinator.section, AppSection.demo);

    await TestApp.drive(tester, app.coordinator.openSection(AppSection.demo));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);

    await app.close(tester);
  });

  testWidgets("the landing page's link to the demo opens its first tab, "
      'closing a todo left over the tabs', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes/7', screen: TestScreen.phone);
    await TestApp.drive(tester, app.coordinator.openSection(AppSection.home));
    await app.settle(tester);
    expect(app.location.path, '/');

    await tester.tap(find.text('Try the demo'));
    await app.settle(tester);
    expect(app.location.path, '/app/todos');
    expect(app.coordinator.module.demoPath.stack, [isA<DemoTabsLayout>()]);
    expect(app.coordinator.module.demoTabs.activeIndex, 0);

    await app.close(tester);
  });

  for (final (url, route, tab) in <(String, AppRoute, int)>[
    ('/app/todos/42', TodoDetailRoute(id: '42'), 0),
    ('/app/notes/7', NoteDetailRoute(id: '7'), 1),
    ('/app/lab/sync', SyncLabRoute(), 3),
    ('/app/lab/search', SearchLabRoute(), 3),
    ('/app/lab/users', UsersLabRoute(), 3),
    ('/app/users/new', AnotherUserSheetRoute(), 0),
    ('/app/users/alice/forget', ForgetUserDialogRoute(userId: 'alice'), 0),
  ]) {
    testWidgets('opened by its URL, $url lies over its tab', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: url, screen: TestScreen.phone);

      expect(tester.takeException(), isNull);
      expect(app.location.path, url);
      expect(app.coordinator.module.demoPath.stack, [
        isA<DemoTabsLayout>(),
        route,
      ]);
      expect(app.coordinator.module.demoTabs.activeIndex, tab);

      await app.close(tester);
    });
  }
}
