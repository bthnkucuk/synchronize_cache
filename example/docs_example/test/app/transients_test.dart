import 'dart:async';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/sync_log/views/sync_log_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/demo_window.dart';
import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

/// The design's rule of transient states (DESIGN.md, "Transient states") on
/// the app's own screens, frame by frame on the fake clock: what is read
/// within the delay is simply there; a button that waits shows its own
/// work in place, after the delay, and nothing moves; a toast never comes
/// while the dialog that caused it is still on screen.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// How much of [finder]'s first widget reaches the screen: the product of
  /// the opacities above it.
  double seen(Finder finder) {
    final found = finder.evaluate();
    if (found.isEmpty) return 0;
    var opacity = 1.0;
    found.first.visitAncestorElements((ancestor) {
      final render = ancestor.renderObject;
      if (render is RenderAnimatedOpacity) opacity *= render.opacity.value;
      if (render is RenderOpacity) opacity *= render.opacity;
      return opacity > 0;
    });
    return opacity;
  }

  /// Whether an indicator of any kind — the design's loading stamp, or a
  /// bare spinner or bar — can be seen in [region].
  bool indicatorIn(Finder region) =>
      [AppLoadingStamp, CircularProgressIndicator, LinearProgressIndicator].any(
        (type) => find
            .descendant(of: region, matching: find.byType(type))
            .evaluate()
            .any((element) => seen(find.byWidget(element.widget)) > 0),
      );

  testWidgets('a todo opened in a tab of its own is simply there: no '
      'loading stamp at any frame, no page without its todo', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    final todo = await TestApp.drive(
      tester,
      session.todos.create(title: 'Harbour inspection'),
    );
    await app.settle(tester);

    unawaited(DemoTabs.open(TodoDetailRoute(id: todo.id)));
    var shown = false;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(
        indicatorIn(find.byType(TodoDetailView)),
        isFalse,
        reason: 'frame $i',
      );
      final page = find.descendant(
        of: find.byType(TodoDetailView),
        matching: find.text('Harbour inspection'),
      );
      if (page.evaluate().isNotEmpty) {
        // Not faded in: the first frame it is there, it is all there.
        if (!shown) expect(seen(page), 1, reason: 'frame $i');
        shown = true;
      }
    }
    expect(shown, isTrue);

    await app.close(tester);
  });

  testWidgets('signing in shows its progress on the user picked, in place, '
      'once it lasts — never a callout under the button, and nothing moves', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/app/sign-in');
    final signIn = find.widgetWithText(FilledButton, 'Sign in');
    final field = find.byType(TextField);
    final rects = [tester.getRect(signIn), tester.getRect(field)];
    AppChoiceCard alice() => tester.widget<AppChoiceCard>(
      find.ancestor(
        of: find.text('ALICE'),
        matching: find.byType(AppChoiceCard),
      ),
    );
    void nothingMoved() {
      expect([tester.getRect(signIn), tester.getRect(field)], rects);
      expect(find.byType(AppCallout), findsNothing);
    }

    final gate = Completer<void>();
    app.backend.hold = gate.future;
    await tester.tap(find.text('ALICE'));
    await tester.pump();
    // Picked at once; not busy yet.
    expect(alice().selected, isTrue);
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(alice().busy, isFalse, reason: 'frame $i');
      expect(tester.widget<TextField>(field).enabled, isNot(isFalse));
      nothingMoved();
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(alice().busy, isTrue);
    expect(
      find.descendant(
        of: find.byType(AppChoiceCard),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(signIn).onPressed, isNull);
    nothingMoved();

    app.backend.hold = null;
    gate.complete();
    await app.settleSync(tester);
    await app.settle(tester);
    expect(app.session.value.userId, 'alice');

    await app.close(tester);
  });

  group('the sync panel', () {
    Future<TestApp> openPanel(WidgetTester tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/sync');
      final session = app.session.value.session!;
      await TestApp.drive(tester, session.todos.create(title: 'Queued'));
      await app.settle(tester);
      return app;
    }

    Finder button(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
    );

    Finder spinnerIn(String label) => find.descendant(
      of: button(label),
      matching: find.byType(CircularProgressIndicator),
    );

    const labels = ['Send now', 'Get changes', 'Sync now', 'Full resync'];

    testWidgets('a run that lasts shows its progress in the button that '
        'started it, after the delay — never a bar under the buttons, and '
        'no button moves', (tester) async {
      final app = await openPanel(tester);
      final rects = {
        for (final label in labels) label: tester.getRect(button(label)),
      };
      void nothingMoved() {
        for (final label in labels) {
          expect(tester.getRect(button(label)), rects[label], reason: label);
        }
        expect(find.byType(LinearProgressIndicator), findsNothing);
      }

      final gate = Completer<void>();
      app.backend.hold = gate.future;
      await tester.tap(find.text('Send now'));
      await tester.pump();
      final sync = app.session.value.session!.sync.service;
      expect(sync.value.isSyncing, isTrue);

      // Within the delay the panel is as it was: the press was the answer.
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(spinnerIn('Send now'), findsNothing, reason: 'frame $i');
        expect(
          tester.widget<ButtonStyleButton>(button('Send now')).onPressed,
          isNotNull,
        );
        nothingMoved();
      }

      await tester.pump(const Duration(milliseconds: 100));
      expect(spinnerIn('Send now'), findsOneWidget);
      for (final label in labels.skip(1)) {
        expect(spinnerIn(label), findsNothing, reason: label);
        expect(
          tester.widget<ButtonStyleButton>(button(label)).onPressed,
          isNull,
          reason: label,
        );
      }
      expect(find.text('Syncing…'), findsOneWidget);
      nothingMoved();

      app.backend.hold = null;
      gate.complete();
      await app.settleSync(tester);
      await tester.pump(AppMotion.pendingMinimum);
      expect(spinnerIn('Send now'), findsNothing);
      expect(
        tester.widget<ButtonStyleButton>(button('Send now')).onPressed,
        isNotNull,
      );
      expect(find.textContaining('Last: Send now'), findsOneWidget);
      nothingMoved();

      await app.close(tester);
    });
  });

  testWidgets('the sync panel grows to what a switch opens — the intervals '
      'of automatic sync — instead of jumping', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync');
    double height() => tester.getSize(find.byType(AppSheetSurface)).height;
    final closed = height();

    await tester.tap(find.text('Automatic sync'));
    await tester.pump();
    await tester.pump();
    await tester.pump(AppMotion.base ~/ 2);
    final between = height();
    await app.settle(tester);
    final open = height();
    expect(open, greaterThan(closed));
    expect(between, inExclusiveRange(closed, open));
    expect(find.text('every minute'), findsOneWidget);

    await tester.tap(find.text('Automatic sync'));
    await app.settle(tester);
    expect(height(), closed);
    await app.close(tester);
  });

  testWidgets("the sync log's Sync now keeps its words and its place: its "
      'progress is in its icon', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log');
    final fab = find.descendant(
      of: find.byType(SyncLogView),
      matching: find.byType(FloatingActionButton),
    );
    final rect = tester.getRect(fab);

    final gate = Completer<void>();
    app.backend.hold = gate.future;
    await tester.tap(fab);
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(tester.getRect(fab), rect, reason: 'frame $i');
      expect(
        find.descendant(of: fab, matching: find.text('Sync now')),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: fab,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    app.backend.hold = null;
    gate.complete();
    await app.settleSync(tester);
    await tester.pump(AppMotion.pendingMinimum);
    expect(tester.getRect(fab), rect);
    expect(
      find.descendant(
        of: fab,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a delete confirmed in a dialog is said in the window once the '
      'dialog is out of sight — never while it closes', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final session = app.session.value.session!;
    await TestApp.drive(tester, session.todos.create(title: 'Delete Me'));
    await app.settle(tester);

    await tester.tap(
      find.descendant(
        of: find.byType(TodosView),
        matching: find.byTooltip('Delete'),
      ),
    );
    await app.settle(tester);
    final dialog = ModalRoute.of(tester.element(find.byType(AlertDialog)))!;

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    final toast = find.descendant(
      of: DemoWindowFinder.window,
      matching: find.text('Deleted “Delete Me” here'),
    );
    double? openWhenToastCame;
    for (var i = 0; i < 100 && openWhenToastCame == null; i++) {
      await TestApp.realTurn(tester);
      await tester.pump(const Duration(milliseconds: 10));
      if (toast.evaluate().isNotEmpty) {
        openWhenToastCame = dialog.animation!.value;
      }
    }
    expect(openWhenToastCame, isNotNull, reason: 'the toast came');
    expect(openWhenToastCame, lessThanOrEqualTo(0.01));

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a pick in a sheet is said once the sheet is out of sight — '
      'the toast never slides in while the sheet slides out', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/design/sort', screen: TestScreen.phone);
    await tester.pump(const Duration(seconds: 1));
    final sheet = ModalRoute.of(tester.element(find.text('NEWEST')))!;

    await tester.tap(find.text('NEWEST'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    double? openWhenToastCame;
    for (var i = 0; i < 150 && openWhenToastCame == null; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (find.text('Sorted by newest').evaluate().isNotEmpty) {
        openWhenToastCame = sheet.animation!.value;
      }
    }
    expect(openWhenToastCame, isNotNull, reason: 'the toast came');
    expect(openWhenToastCame, lessThanOrEqualTo(0.01));

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  group('the docs', () {
    testWidgets('a page the library has shows no loading stamp at any frame', (
      tester,
    ) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/docs/quick-start');
      expect(find.byType(DocArticle), findsOneWidget);

      unawaited(app.coordinator.navigate(DocsIndexRoute()));
      await app.settle(tester);
      unawaited(app.coordinator.navigate(DocsPageRoute(slug: 'quick-start')));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        expect(
          indicatorIn(find.byType(DocsPageView)),
          isFalse,
          reason: 'frame $i',
        );
      }
      expect(find.byType(DocArticle), findsOneWidget);

      await app.close(tester);
    });

    testWidgets('the index never shows a page without its first paragraph', (
      tester,
    ) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/');

      unawaited(app.coordinator.navigate(DocsIndexRoute()));
      Finder rows() => find.descendant(
        of: find.byType(DocsIndexView),
        matching: find.byType(AppListRow),
      );
      int described() => rows()
          .evaluate()
          .where((row) => (row.widget as AppListRow).subtitle != null)
          .length;
      int? first;
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        if (first == null && rows().evaluate().isNotEmpty) first = described();
      }
      expect(first, isNotNull, reason: 'the rows came');
      expect(first, greaterThan(0));
      // The first frame with rows had every paragraph the index shows.
      expect(first, described());

      await app.close(tester);
    });
  });
}
