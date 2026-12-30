import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

void main() {
  test('both themes are Material 3, built from their palettes', () {
    for (final (theme, colors) in [
      (AppTheme.light(), AppColors.light),
      (AppTheme.dark(), AppColors.dark),
    ]) {
      expect(theme.useMaterial3, isTrue);
      expect(theme.brightness, colors.brightness);
      expect(theme.scaffoldBackgroundColor, colors.paper);
      expect(theme.extension<AppColors>(), colors);
      expect(theme.extension<AppTypography>(), isNotNull);
      expect(theme.splashFactory, NoSplash.splashFactory);
      expect(theme.cardTheme.elevation, 0);
      expect(theme.cardTheme.shape, isA<AppHardShadowBorder>());
      expect(theme.dialogTheme.shape, isA<AppHardShadowBorder>());
      expect(theme.appBarTheme.scrolledUnderElevation, 0);
    }
  });

  test('scrollbars are themed', () {
    final scrollbar = AppTheme.light().scrollbarTheme;
    expect(scrollbar.thumbColor, isNotNull);
    expect(scrollbar.thickness?.resolve({}), 6);
    expect(scrollbar.thickness?.resolve({WidgetState.hovered}), 9);
    expect(scrollbar.thumbVisibility, isNotNull);
  });

  testWidgets('AppScrollBehavior puts a scrollbar on scroll views both ways', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      const Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: 2000, height: 40),
          ),
          Expanded(child: SingleChildScrollView(child: SizedBox(height: 4000))),
        ],
      ),
    );
    expect(find.byType(Scrollbar), findsNWidgets(2));
  });

  testWidgets('a FilledButton is a raised yellow sticker that presses flat '
      'onto its shadow', (tester) async {
    await pumpDesign(
      tester,
      Center(
        child: FilledButton(onPressed: () {}, child: const Text('Send now')),
      ),
    );
    AppHardShadowBorder shape() {
      final material = tester.widget<Material>(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.byType(Material),
        ),
      );
      return material.shape! as AppHardShadowBorder;
    }

    final material = tester.widget<Material>(
      find.descendant(
        of: find.byType(FilledButton),
        matching: find.byType(Material),
      ),
    );
    expect(material.color, AppColors.light.accent);
    expect(shape().shadowOffset, const Offset(4, 4));
    expect(shape().pressOffset, Offset.zero);
    expect(shape().side.color, AppColors.light.stickerInk);

    final before = tester.getTopLeft(find.text('Send now'));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Send now')),
    );
    await tester.pump();
    expect(shape().pressOffset, const Offset(4, 4));
    expect(
      tester.getTopLeft(find.text('Send now')) - before,
      const Offset(4, 4),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(shape().pressOffset, Offset.zero);
  });

  testWidgets('a focused button shows the focus ring', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await pumpDesign(
      tester,
      Center(
        child: OutlinedButton(
          focusNode: focus,
          onPressed: () {},
          child: const Text('Get changes'),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    final material = tester.widget<Material>(
      find.descendant(
        of: find.byType(OutlinedButton),
        matching: find.byType(Material),
      ),
    );
    final side = (material.shape! as OutlinedBorder).side;
    expect(side.color, AppColors.light.focus);
    expect(side.width, AppTokens.focusWidth);
  });

  test('AppHardShadowBorder keeps its shadow through copyWith, scale and '
      'lerp', () {
    const border = AppHardShadowBorder(
      side: BorderSide(width: 2),
      borderRadius: BorderRadius.all(Radius.circular(6)),
      shadowOffset: Offset(4, 4),
      shadowColor: Color(0xFF151515),
    );
    final copied = border.copyWith(side: const BorderSide(width: 3));
    expect(copied.shadowOffset, const Offset(4, 4));
    expect(copied.side.width, 3);
    expect(
      (border.scale(2) as AppHardShadowBorder).shadowOffset,
      const Offset(8, 8),
    );
    final pressed = border.copyWith(pressOffset: const Offset(4, 4));
    final half = ShapeBorder.lerp(border, pressed, 0.5)! as AppHardShadowBorder;
    expect(half.pressOffset, const Offset(2, 2));
    final fromPlain = ShapeBorder.lerp(
      const RoundedRectangleBorder(),
      border,
      1,
    );
    expect(fromPlain, isA<AppHardShadowBorder>());
    const rect = Rect.fromLTWH(0, 0, 100, 40);
    expect(
      pressed.getOuterPath(rect).getBounds(),
      rect.shift(const Offset(4, 4)),
    );
  });

  testWidgets('the hard shadow is painted outside the face', (tester) async {
    await pumpDesign(
      tester,
      Center(
        child: FilledButton(onPressed: () {}, child: const Text('Send now')),
      ),
    );
    expect(
      find.descendant(
        of: find.byType(FilledButton),
        matching: find.byType(CustomPaint),
      ),
      paints..path(color: AppColors.light.shadow),
    );
  });

  testWidgets('page transitions stand still with reduced motion', (
    tester,
  ) async {
    Widget transition(BuildContext context) =>
        const AppPageTransitionsBuilder().buildTransitions<void>(
          MaterialPageRoute<void>(builder: (_) => const SizedBox()),
          context,
          const AlwaysStoppedAnimation(0.5),
          const AlwaysStoppedAnimation(0),
          const Text('Page'),
        );
    late Widget still;
    late Widget moving;
    await pumpDesign(
      tester,
      Builder(builder: (context) => still = transition(context)),
    );
    await pumpDesign(
      tester,
      Builder(builder: (context) => moving = transition(context)),
      reducedMotion: false,
    );
    expect(still, isA<Text>());
    expect(moving, isA<FadeTransition>());
  });
}
