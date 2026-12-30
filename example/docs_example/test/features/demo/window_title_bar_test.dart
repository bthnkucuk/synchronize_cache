import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/widgets/user_pill.dart';
import 'package:docs_example/features/sync/widgets/sync_status_pill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The pills of the demo window's title bar — the device, the user, the
/// sync status — are laid out the way the site's masthead lays out its
/// actions: each in the design's `AppMastheadAction`, hit
/// `AppTokens.minTarget` tall, on one line, the masthead's gap from one
/// hit area to the next; the user's chip and icon drawn
/// `AppTokens.mastheadActionHeight` tall; and no pill adds padding of its
/// own around what it draws.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  /// The gap between two actions' hit areas: the masthead's gap between
  /// their outlines, less the slack each is hit beyond its outline.
  const hitGap =
      AppTokens.mastheadGap -
      (AppTokens.minTarget - AppTokens.mastheadActionHeight);

  Finder actions() => find.descendant(
    of: DemoWindowFinder.window,
    matching: find.byType(AppMastheadAction),
  );

  List<Rect> rects(WidgetTester tester) => [
    for (final element in actions().evaluate())
      tester.getRect(find.byWidget(element.widget)),
  ];

  testWidgets('on a desktop: the device, the user and the sync status, one '
      'height and one line, the masthead\'s gap between the user and the '
      'status', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');

    final [device, user, status] = rects(tester);
    for (final rect in [device, user, status]) {
      expect(rect.height, AppTokens.minTarget);
      expect(rect.center.dy, device.center.dy);
    }
    expect(status.left - user.right, hitGap);

    // The chip is drawn as tall as every masthead action, centered.
    final chip = tester.getRect(
      find
          .descendant(
            of: find.byType(ActionChip),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(chip.height, AppTokens.mastheadActionHeight);
    expect(chip.center.dy, user.center.dy);

    // Nothing around what the pills draw.
    expect(
      tester.getSize(find.byType(UserPill)).width,
      tester.getSize(find.byType(ActionChip)).width,
    );
    expect(
      tester.getSize(find.byType(SyncStatusPill)),
      tester.getSize(find.byType(AppStatusPill)),
    );

    await app.close(tester);
  });

  testWidgets('on a phone: the pills on the title bar\'s second line, laid '
      'out the same way; the user an icon drawn as tall', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos', screen: TestScreen.phone);

    final all = rects(tester);
    expect(all, hasLength(3));
    for (final rect in all) {
      expect(rect.height, AppTokens.minTarget);
      expect(rect.center.dy, all.first.center.dy);
    }
    final icon = find.descendant(
      of: find.byType(UserPill),
      matching: find.byType(IconButton),
    );
    expect(icon, findsOneWidget);
    final drawn = tester.getRect(
      find.descendant(of: icon, matching: find.byType(Material)).first,
    );
    expect(drawn.height, AppTokens.mastheadActionHeight);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });
}
