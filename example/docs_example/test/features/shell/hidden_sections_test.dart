import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The site's sections stay alive while another is on screen — zenrouter
/// keeps every branch of the shell in an `IndexedStack`, which hides a
/// branch but does not stop its animations. The shell mutes the tickers of
/// every section but the one on screen.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Finder destination(String label) => find.descendant(
    of: find.byType(NavigationRail),
    matching: find.text(label),
  );

  bool tickersOn(WidgetTester tester, Finder finder) =>
      TickerMode.valuesOf(tester.element(finder)).enabled;

  testWidgets("the landing page's animations stop while the reader is in the "
      'docs, and run again on the way back', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester);
    final diagrams = find.byType(AppSyncDiagram, skipOffstage: false);
    expect(diagrams, findsNWidgets(2));
    expect(tickersOn(tester, diagrams.first), isTrue);
    // The diagrams animate: the landing page asks for the next frame.
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.tap(destination('Docs'));
    await app.settle(tester);
    expect(app.location.path, '/docs');
    expect(diagrams, findsNWidgets(2), reason: 'the landing page stays alive');
    for (final diagram in diagrams.evaluate()) {
      expect(TickerMode.valuesOf(diagram).enabled, isFalse);
    }
    // Nothing on screen moves, so nothing asks for a frame: the app is idle.
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.tap(destination('Home'));
    await app.settle(tester);
    expect(app.location.path, '/');
    expect(tickersOn(tester, diagrams.first), isTrue);
    expect(tester.binding.hasScheduledFrame, isTrue);

    await app.close(tester);
  });

  testWidgets('only the section on screen has its tickers on', (tester) async {
    final app = TestApp(bundle: bundle);
    await app.pump(tester, location: '/docs');
    for (final (label, path) in const [
      ('Home', '/'),
      ('App', null),
      ('Logs', '/logs'),
      ('Docs', '/docs'),
    ]) {
      await tester.tap(destination(label));
      await app.settle(tester);
      if (path != null) expect(app.location.path, path);
      final on = <String>[
        for (final (name, finder) in [
          ('Home', find.byType(AppSyncDiagram, skipOffstage: false).first),
          ('Docs', find.text('Every page', skipOffstage: false)),
        ])
          if (finder.evaluate().isNotEmpty && tickersOn(tester, finder)) name,
      ];
      expect(on, [
        if (label == 'Home' || label == 'Docs') label,
      ], reason: label);
    }
    await app.close(tester);
  });
}
