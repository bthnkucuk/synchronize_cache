import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// What a screen reader finds in the demo's window (QA 2026-09-28 #7, #8).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('the user pill is a button — "Signed in as alice", no '
      'checkbox — that opens the user sheet', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    expect(
      tester.getSemantics(find.byType(UserPill)),
      isSemantics(
        label: 'Signed in as alice',
        isButton: true,
        hasCheckedState: false,
        hasTapAction: true,
      ),
    );
    // Nothing else of the chip is read: neither its tooltip nor its name
    // a second time.
    expect(find.bySemanticsLabel('alice'), findsNothing);

    tester.semantics.tap(find.semantics.byLabel('Signed in as alice'));
    await app.settle(tester);
    expect(app.location.path, '/app/user');
    expect(app.coordinator.module.demoPath.activeRoute, isA<UserSheetRoute>());

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets("a tab that is not on screen is not read: on every tab but "
      'Todos the only "New todo" is the tab strip\'s own button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    /// The nodes a screen reader names "New todo" — by their label, or by
    /// their tooltip, which the web reads as the name.
    List<SemanticsNode> newTodos() => find.semantics
        .byPredicate((node) {
          final data = node.getSemanticsData();
          return data.label == 'New todo' || data.tooltip == 'New todo';
        })
        .evaluate()
        .toList();

    // On the Todos tab: the strip's, and the list's own.
    expect(newTodos().length, greaterThan(1));

    for (final section in ['Notes', 'Search', 'Lab', 'Sync log']) {
      await tester.tap(DemoWindowFinder.section(section));
      await app.settle(tester);
      expect(newTodos(), hasLength(1), reason: section);
      expect(
        newTodos().single,
        isSemantics(tooltip: 'New todo', isButton: true),
        reason: 'the tab strip\'s + on $section',
      );
      // The empty Todos list, hidden, is not read.
      expect(find.bySemanticsLabel('No todos yet'), findsNothing);
    }

    await app.close(tester);
    semantics.dispose();
  });

  testWidgets("a note's row reads its title and its body apart", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes');
    await TestApp.drive(
      tester,
      app.session.value.session!.notes.create(
        title: 'qa-a note one',
        body: 'qa body text',
      ),
    );
    await app.settle(tester);

    final row = tester.getSemantics(find.text('qa-a note one'));
    // One line each — the web reads them with a pause between.
    expect(row.label, startsWith('qa-a note one\nqa body text\n'));

    await app.close(tester);
    semantics.dispose();
  });
}
