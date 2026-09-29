import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

/// A row the reader is on keeps its focus when rows arrive above it — a
/// sync that pulls, another device's write, the live log. A lazy list
/// matched its rows by place, not by key: the row that slid down was built
/// anew, and the focus a click or Tab gave it went with the old one (QA
/// round 4, N18: the log line whose sheet closed had nothing to give the
/// focus back to).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  FocusNode deleteOf(WidgetTester tester, String title) => Focus.of(
    tester.element(
      find.descendant(
        of: find.widgetWithText(AppListRow, title),
        matching: find.byIcon(LucideIcons.trash2),
      ),
    ),
  );

  testWidgets('the todos: a row\'s Delete keeps the focus as a todo '
      'arrives above it', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    final todos = app.session.value.session!.todos;
    await TestApp.drive(tester, todos.create(title: 'Keys'));
    await app.settle(tester);
    final delete = deleteOf(tester, 'Keys')..requestFocus();
    await tester.pump();
    expect(delete.hasPrimaryFocus, isTrue);

    // Sorted by priority, then title: it comes first.
    await TestApp.drive(tester, todos.create(title: 'Aardvark'));
    await app.settle(tester);
    expect(
      tester.getTopLeft(find.text('Aardvark')).dy,
      lessThan(tester.getTopLeft(find.text('Keys')).dy),
    );
    expect(deleteOf(tester, 'Keys'), same(delete), reason: 'the same row');
    expect(delete.hasPrimaryFocus, isTrue, reason: 'and its focus');

    await app.close(tester);
  });

  testWidgets('the notes likewise', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/notes');
    final notes = app.session.value.session!.notes;
    await TestApp.drive(tester, notes.create(title: 'Keys'));
    await app.settle(tester);
    final delete = deleteOf(tester, 'Keys')..requestFocus();
    await tester.pump();

    await TestApp.drive(tester, notes.create(title: 'Aardvark'));
    await app.settle(tester);
    expect(deleteOf(tester, 'Keys'), same(delete), reason: 'the same row');
    expect(delete.hasPrimaryFocus, isTrue, reason: 'and its focus');

    await app.close(tester);
  });
}
