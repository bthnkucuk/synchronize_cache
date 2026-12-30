import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/lab/views/lab_new_item_sheet_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The Search lab, without writing a hundred thousand rows: what it offers,
/// what it says about the index, a run of the generator, and the "Add one
/// item" form as a sheet route over it. Ported from the earlier demo's
/// `search_lab_widget_test.dart`.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// The Search lab with [items] generated items, indexed — nine unless
  /// asked for.
  Future<(TestApp, Session)> open(
    WidgetTester tester, {
    String location = '/app/lab/search',
    TestScreen screen = TestScreen.desktop,
    int items = 9,
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: location, screen: screen);
    final session = app.session.value.session!;
    Future<void> fill() async {
      await session.labData.generate(count: items);
      await session.search.indexNow();
      await session.labRunner.refresh();
    }

    await TestApp.drive(tester, fill());
    await app.settle(tester);
    return (app, session);
  }

  Finder inLab(Finder finder) =>
      find.descendant(of: find.byType(SearchLabView), matching: finder);

  /// Scrolls [what] into view: the page builds its cards as they scroll in.
  Future<void> reveal(WidgetTester tester, Finder what) async {
    await tester.scrollUntilVisible(
      what,
      300,
      scrollable: inLab(find.byType(Scrollable)).first,
    );
    await tester.pump();
  }

  /// Pumps until [done] — a run of the runner, a timing — at most a while.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 400 && !done(); i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (i % 10 == 9) await TestApp.realTurn(tester);
    }
    expect(done(), isTrue, reason: 'never came');
    await tester.pump();
  }

  testWidgets('it offers every size, the wipe and the mix it writes', (
    tester,
  ) async {
    final (app, _) = await open(tester);

    for (final size in labBulkSizes) {
      expect(inLab(find.text('+${size ~/ 1000}k')), findsOneWidget);
    }
    expect(inLab(find.text('Wipe lab data')), findsOneWidget);
    expect(inLab(find.textContaining(labMixDescription)), findsOneWidget);
    expect(
      inLab(find.textContaining('takes minutes in a browser')),
      findsOneWidget,
    );
    expect(DemoWindowFinder.activeId(tester), '/app/lab/search');

    await app.close(tester);
  });

  testWidgets('it says why the index was last filled from scratch', (
    tester,
  ) async {
    final (app, _) = await open(tester);

    // The engine decides this inside `start()`, before any page exists —
    // `lastRebuild` is the only way a page can show it.
    expect(
      inLab(find.textContaining('Last rebuild: first start')),
      findsOneWidget,
    );
    expect(inLab(find.textContaining('5 kinds')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('it reports what the index holds and what the lab wrote', (
    tester,
  ) async {
    final (app, _) = await open(tester);

    expect(inLab(find.textContaining('9 documents indexed')), findsOneWidget);
    expect(inLab(find.textContaining('4 quotes')), findsOneWidget);

    await app.close(tester);
  });

  // QA 2026-09-28 #12: "1 documents indexed".
  testWidgets('one item is one document, said in the singular', (tester) async {
    final (app, _) = await open(tester, items: 1);

    expect(inLab(find.textContaining('1 document indexed')), findsOneWidget);
    expect(inLab(find.textContaining('documents')), findsNothing);
    expect(
      inLab(
        find.textContaining(RegExp(r'Lab rows: 1 (article|quote|message)$')),
      ),
      findsOneWidget,
    );

    await app.close(tester);
  });

  testWidgets('a run writes the rows and indexes them — the report, the '
      'index line and the totals say so; a wipe takes them away', (
    tester,
  ) async {
    final (app, session) = await open(tester);
    final runner = session.labRunner;

    await tester.tap(inLab(find.text('+1k')));
    await tester.pump();
    expect(runner.value.running, isTrue);
    await until(tester, () => !runner.value.running);

    expect(runner.value.report, startsWith('Wrote 1000 items'));
    expect(inLab(find.textContaining('Wrote 1000 items')), findsOneWidget);
    await until(
      tester,
      () =>
          inLab(find.textContaining('1,009 documents indexed'))
              .evaluate()
              .isNotEmpty,
    );

    await tester.tap(inLab(find.text('Wipe lab data')));
    await tester.pump();
    await until(tester, () => !runner.value.running);
    expect(runner.value.report, contains('removed 1009 of them'));
    expect(runner.value.totals.values, everyElement(0));

    await app.close(tester);
  });

  testWidgets('the stuck card offers looking, retrying and giving up — '
      'nothing to act on until somebody looked and found something', (
    tester,
  ) async {
    final (app, _) = await open(tester);
    await reveal(tester, inLab(find.text('Look')));

    FilledButton retry() => tester.widget<FilledButton>(
      inLab(find.widgetWithText(FilledButton, 'Retry them')),
    );
    expect(retry().onPressed, isNull);

    await tester.tap(inLab(find.text('Look')));
    await until(
      tester,
      () => inLab(find.text('Nothing is stuck.')).evaluate().isNotEmpty,
    );
    expect(retry().onPressed, isNull);
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Read the stuck list'),
      ),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('"Add one item" is a sheet over the window: the kind, the '
      'channel of a message, and how long the row took to be found', (
    tester,
  ) async {
    final (app, _) = await open(tester);
    await reveal(tester, inLab(find.text('Add one item…')));

    await tester.tap(inLab(find.text('Add one item…')));
    await app.settle(tester);
    expect(app.location.path, '/app/lab/search/new');
    expect(app.coordinator.module.demoPath.stack, [
      isA<DemoTabsLayout>(),
      LabNewItemSheetRoute(),
    ]);
    Finder inSheet(Finder finder) =>
        find.descendant(of: find.byType(LabNewItemSheetView), matching: finder);
    // Messages first, so the channel is asked for too.
    expect(inSheet(find.text('Sender')), findsOneWidget);
    expect(inSheet(find.text('#${labChannels.first}')), findsOneWidget);

    await tester.tap(inSheet(find.text('Quotes')));
    await tester.pump();
    expect(inSheet(find.text('Author')), findsOneWidget);
    expect(inSheet(find.text('#${labChannels.first}')), findsNothing);

    await tester.tap(inSheet(find.text('Add it and time it')));
    await until(
      tester,
      () =>
          inSheet(find.textContaining('Searchable after'))
              .evaluate()
              .isNotEmpty,
    );
    expect(inSheet(find.textContaining('"zeplin"')), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(app.location.path, '/app/lab/search');

    await app.close(tester);
  });

  testWidgets('the attachment card needs a note to attach to', (tester) async {
    final (app, _) = await open(tester);
    await reveal(tester, inLab(find.text('Attach a text to the newest note')));

    await tester.tap(inLab(find.text('Attach a text to the newest note')));
    await TestApp.realTurn(tester);
    await app.settle(tester);
    expect(
      find.descendant(
        of: DemoWindowFinder.window,
        matching: find.text('Add a note first'),
      ),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows the lab without an overflow', (
    tester,
  ) async {
    final (app, _) = await open(tester, screen: TestScreen.narrow);
    await reveal(tester, inLab(find.text('Look')));

    expect(tester.takeException(), isNull);

    await app.close(tester);
  });
}
