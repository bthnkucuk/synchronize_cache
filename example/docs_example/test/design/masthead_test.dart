import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// The masthead's row of actions: every action one height and one style — a
/// sheet with a 2 px ink outline and a 2 px hard shadow — whatever is put
/// into it: the search trigger, the design's status pill, a Material chip
/// in a menu, an icon button. The gap token parts the trigger from the
/// actions and the actions from each other, and the status pill keeps its
/// size whatever it says, so nothing beside it moves.
void main() {
  /// The site's masthead as the demo fills it today: the search, a row of
  /// the status pill and the user's chip in a menu, the theme button.
  Widget masthead({
    required AppConnection connection,
    int pending = 0,
    bool compact = false,
    double searchWidth = 280,
    VoidCallback? onPill,
  }) => Scaffold(
    appBar: AppMasthead(
      title: const AppLogo(),
      search: AppSearchTrigger(
        onPressed: () {},
        shortcut: '⌘K',
        width: searchWidth,
        compact: compact,
      ),
      actions: [
        Row(
          mainAxisSize: .min,
          children: [
            AppStatusPill(
              key: const Key('pill'),
              connection: connection,
              pending: pending,
              compact: compact,
              onTap: onPill ?? () {},
            ),
            // The user: a chip in a menu, or its icon on a phone.
            PopupMenuButton<int>(
              key: const Key('user'),
              tooltip: 'Signed in as alice',
              icon: compact ? const Icon(LucideIcons.userRound) : null,
              itemBuilder: (_) => const [
                PopupMenuItem(value: 1, child: Text('Sign out')),
              ],
              child: compact
                  ? null
                  : const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: AppTokens.spaceSm,
                      ),
                      child: Chip(
                        avatar: Icon(LucideIcons.userRound),
                        label: Text('alice'),
                      ),
                    ),
            ),
          ],
        ),
        IconButton(
          key: const Key('theme'),
          tooltip: 'Theme',
          icon: const Icon(LucideIcons.sun),
          onPressed: () {},
        ),
      ],
    ),
  );

  Finder trigger() => find.byType(AppSearchTrigger);
  Finder pill() => find.byKey(const Key('pill'));

  for (final (size, text) in [(desktop, 1.0), (tablet, 1.5)]) {
    testWidgets('${size.width.toInt()} wide, text at $text×: every action '
        'is one height and one style, the gap token between them', (
      tester,
    ) async {
      await pumpDesign(
        tester,
        masthead(
          connection: AppConnection.online,
          pending: 3,
          searchWidth: size == desktop ? 280 : 200,
        ),
        size: size,
        textScale: text,
        scaffold: false,
      );
      final colors = AppColors.of(tester.element(trigger()));
      final outlines = [
        for (final action in [
          trigger(),
          pill(),
          find.byType(Chip),
          find.byKey(const Key('theme')),
        ])
          _Outline.of(tester, action),
      ];
      for (final outline in outlines) {
        expect(
          outline.rect.height,
          AppTokens.mastheadActionHeight,
          reason: outline.what,
        );
        expect(outline.rect.center.dy, outlines.first.rect.center.dy);
        expect(outline.fill, colors.sheet, reason: outline.what);
        expect(outline.line, colors.ink, reason: outline.what);
        expect(outline.lineWidth, AppTokens.borderWidth, reason: outline.what);
        expect(outline.shadow, AppTokens.shadowSm, reason: outline.what);
        expect(outline.radius, AppTokens.radiusSm, reason: outline.what);
      }
      // The search trigger, then the actions, the gap token apart.
      final [search, status, _, theme] = outlines;
      expect(status.rect.left - search.rect.right, AppTokens.mastheadGap);
      final chip = outlines[2];
      expect(
        theme.rect.left - chip.rect.right,
        greaterThanOrEqualTo(AppTokens.mastheadGap),
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final compact in [false, true]) {
    testWidgets('${compact ? 'on a phone' : 'on a desktop'}: tapped, and '
        'saying anything it can say, the status pill keeps its size and '
        'the search trigger does not move', (tester) async {
      late StateSetter setState;
      var connection = AppConnection.online;
      var pending = 0;
      var taps = 0;
      await pumpDesign(
        tester,
        StatefulBuilder(
          builder: (context, set) {
            setState = set;
            return masthead(
              connection: connection,
              pending: pending,
              compact: compact,
              onPill: () => set(() {
                taps++;
                connection = AppConnection.syncing;
              }),
            );
          },
        ),
        size: compact ? phone : desktop,
        scaffold: false,
        reducedMotion: false,
      );
      final size = tester.getSize(pill());
      final outline = _Outline.of(tester, pill()).rect.size;
      final search = tester.getTopLeft(trigger());

      void same(String when) {
        expect(tester.getSize(pill()), size, reason: when);
        final now = _Outline.of(tester, pill()).rect.size;
        expect(now.width, moreOrLessEquals(outline.width), reason: when);
        expect(now.height, moreOrLessEquals(outline.height), reason: when);
        expect(tester.getTopLeft(trigger()), search, reason: when);
      }

      // Hovered, pressed and let go: the face sinks, the box stays.
      final gesture = await tester.createGesture(kind: .mouse);
      await gesture.addPointer(location: tester.getCenter(pill()));
      addTearDown(gesture.removePointer);
      await tester.pump(const Duration(milliseconds: 200));
      same('hovered');
      await gesture.down(tester.getCenter(pill()));
      await tester.pump(const Duration(milliseconds: 50));
      same('pressed');
      await gesture.up();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        same('tapped, frame $i');
      }
      expect(taps, 1);

      for (final state in AppConnection.values) {
        for (final count in [0, 3, 42, 1234]) {
          setState(() {
            connection = state;
            pending = count;
          });
          await tester.pump(const Duration(milliseconds: 16));
          same('${state.name}, $count waiting');
        }
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('what the pill says in words is still said: to a screen reader '
      'and, with the count, on a sticker', (tester) async {
    await pumpDesign(
      tester,
      masthead(connection: AppConnection.offline, pending: 3),
      size: desktop,
      scaffold: false,
    );
    expect(find.bySemanticsLabel('Offline, 3 waiting'), findsOne);
    expect(
      find.descendant(of: pill(), matching: find.byType(AppCountSticker)),
      findsOne,
    );
    expect(find.descendant(of: pill(), matching: find.text('3')), findsOne);
  });

  testWidgets('an action with nothing to show takes no gap', (tester) async {
    await pumpDesign(
      tester,
      Scaffold(
        appBar: AppMasthead(
          search: AppSearchTrigger(onPressed: () {}, width: 280),
          actions: [
            const SizedBox.shrink(),
            IconButton(
              key: const Key('theme'),
              tooltip: 'Theme',
              icon: const Icon(LucideIcons.sun),
              onPressed: () {},
            ),
          ],
        ),
      ),
      size: desktop,
      scaffold: false,
    );
    final search = _Outline.of(tester, trigger()).rect;
    final theme = _Outline.of(tester, find.byKey(const Key('theme'))).rect;
    expect(theme.left - search.right, AppTokens.mastheadGap);
  });
}

/// The box an action's outline is drawn around, and how it is drawn: a
/// decorated box with a border, or the Material of a Material button or
/// chip with a hard-shadow shape.
final class _Outline {
  const new(
    this.what,
    this.rect, {
    required this.fill,
    required this.line,
    required this.lineWidth,
    required this.shadow,
    required this.radius,
  });

  factory of(WidgetTester tester, Finder action) {
    final what = action.describeMatch(Plurality.one);
    final drawn = find.descendant(
      of: action,
      matchRoot: true,
      matching: find.byWidgetPredicate(
        (widget) =>
            (widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).border != null) ||
            (widget is Material && widget.shape is AppHardShadowBorder),
      ),
    );
    final widget = tester.widget(drawn.first);
    final rect = tester.getRect(drawn.first);
    if (widget is DecoratedBox) {
      final box = widget.decoration as BoxDecoration;
      final side = (box.border! as Border).top;
      final shadows = box.boxShadow ?? const [];
      return _Outline(
        what,
        rect,
        fill: box.color,
        line: side.color,
        lineWidth: side.width,
        shadow: shadows.isEmpty ? 0 : shadows.single.offset.dx,
        radius: (box.borderRadius! as BorderRadius).topLeft.x,
      );
    }
    final material = widget as Material;
    final shape = material.shape! as AppHardShadowBorder;
    // A chip paints its fill on an ink inside its Material.
    final ink = find.descendant(of: drawn.first, matching: find.byType(Ink));
    final fill =
        material.color ??
        (ink.evaluate().isEmpty
            ? null
            : (tester.widget<Ink>(ink.first).decoration as ShapeDecoration?)
                  ?.color);
    return _Outline(
      what,
      rect,
      fill: fill,
      line: shape.side.color,
      lineWidth: shape.side.width,
      shadow: shape.shadowOffset.dx,
      radius: (shape.borderRadius as BorderRadius).topLeft.x,
    );
  }

  final String what;
  final Rect rect;
  final Color? fill;
  final Color line;
  final double lineWidth;
  final double shadow;
  final double radius;
}
