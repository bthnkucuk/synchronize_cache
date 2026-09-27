import 'package:docs_example/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone, a tablet and a desktop window.
const phone = Size(390, 844);
const narrowPhone = Size(320, 640);
const tablet = Size(900, 800);
const desktop = Size(1440, 900);

/// Pumps [child] the way the app shows it: the app's theme in [brightness],
/// its scroll behavior, its toast layer, at [size] with [textScale].
///
/// [reducedMotion] is on by default so `pumpAndSettle` settles: with it
/// off, the spinners and the hero diagram move for as long as they are on
/// screen.
Future<void> pumpDesign(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
  Size size = phone,
  double textScale = 1,
  bool reducedMotion = true,
  bool scaffold = true,
  bool scroll = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  Widget body = child;
  if (scroll) {
    body = SingleChildScrollView(
      padding: const EdgeInsets.all(AppTokens.spaceMd),
      child: child,
    );
  }
  await tester.pumpWidget(
    DesignHarness(
      brightness: brightness,
      textScale: textScale,
      reducedMotion: reducedMotion,
      home: scaffold ? Scaffold(body: body) : body,
    ),
  );
}

class DesignHarness extends StatelessWidget {
  const DesignHarness({
    super.key,
    required this.home,
    this.brightness = Brightness.light,
    this.textScale = 1,
    this.reducedMotion = true,
  });

  final Widget home;
  final Brightness brightness;
  final double textScale;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light,
      scrollBehavior: const AppScrollBehavior(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
          disableAnimations: reducedMotion,
        ),
        child: AppToastLayer(child: child!),
      ),
      home: home,
    );
  }
}
