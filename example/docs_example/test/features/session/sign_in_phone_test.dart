import 'package:docs_example/design/design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// A field's helper and error say all of what they say on a phone: they
/// wrap rather than end in "…". On an iPhone (402 pt) the sign-in's rule
/// read `Any name works: 1–32 letters, digits, "-" or "_", st…` — the
/// part that says what a name must start with was cut, and a refused
/// name's message with it (iOS round, 2026-10-01). Measured in the app's
/// own fonts, as a phone draws them — not the test font, whose every glyph
/// is a square.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() async {
    bundle = DocsTestBundle.load();
    for (final MapEntry(key: family, value: files) in AppFonts.files.entries) {
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(rootBundle.load(file));
      }
      await loader.load();
    }
  });

  /// Whether the text [finder] finds was cut to fit.
  bool cut(WidgetTester tester, Finder finder) =>
      tester.renderObject<RenderParagraph>(finder).didExceedMaxLines;

  for (final screen in [TestScreen.narrow, TestScreen.phone]) {
    testWidgets('${screen.name}: the sign-in\'s rule and a refused name\'s '
        'message wrap, whole', (tester) async {
      final app = TestApp(bundle: bundle);
      await app.pump(tester, location: '/app/sign-in', screen: screen);

      final rule = find.textContaining('Any name works');
      // The sign-in is a list built as it scrolls: the field comes into it.
      await tester.scrollUntilVisible(
        rule,
        100,
        scrollable: find
            .descendant(
              of: find.byType(SuperListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(cut(tester, rule), isFalse, reason: 'the rule is whole');

      await tester.enterText(find.byType(TextField), 'no spaces please');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await app.settle(tester);
      final refused = find.textContaining('A user name is');
      expect(refused, findsOneWidget);
      expect(cut(tester, refused), isFalse, reason: 'the message is whole');

      await app.close(tester);
    });
  }
}
