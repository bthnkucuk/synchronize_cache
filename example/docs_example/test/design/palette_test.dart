import 'package:docs_example/design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// A navigator driven by pages, the way the router drives the app's: a page
/// with a counter and an "Open" button, and — once it is tapped — a palette
/// page over it, until the navigator reports the palette removed.
class _Host extends StatefulWidget {
  const new({this.onRemoved});

  final ValueChanged<Page<Object?>>? onRemoved;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Navigator(
    pages: [
      MaterialPage<void>(
        key: const ValueKey('page'),
        child: _Page(onOpen: () => setState(() => _open = true)),
      ),
      if (_open)
        AppPalettePage<Object?>(
          key: const ValueKey('palette'),
          name: 'Palette',
          child: AppPalette(
            field: AppPaletteInput(
              controller: TextEditingController(text: 'outbox'),
              hintText: 'Search the docs…',
              autofocus: false,
              onClose: () => setState(() => _open = false),
            ),
            body: ListView(
              shrinkWrap: true,
              children: const [
                AppListRow(title: Text('Outbox')),
                AppListRow(title: Text('Outbox indexes')),
              ],
            ),
            footer: const Text('2 pages'),
          ),
        ),
    ],
    onDidRemovePage: (page) {
      widget.onRemoved?.call(page);
      setState(() => _open = false);
    },
  );
}

/// The page beneath: its state proves it stays mounted.
class _Page extends StatefulWidget {
  const new({required this.onOpen});

  final VoidCallback onOpen;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Align(
      alignment: Alignment.bottomLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Page $taps'),
          FilledButton(
            onPressed: () {
              setState(() => taps++);
              widget.onOpen();
            },
            child: const Text('Open'),
          ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('the trigger looks like the field it opens: the icon, the '
      'placeholder and the shortcut, and says so to a screen reader', (
    tester,
  ) async {
    var pressed = 0;
    await pumpDesign(
      tester,
      Center(
        child: AppSearchTrigger(onPressed: () => pressed++, shortcut: '⌘K'),
      ),
      size: desktop,
    );
    expect(find.text('Search the docs…'), findsOneWidget);
    expect(find.text('⌘K'), findsOneWidget);
    expect(find.byIcon(LucideIcons.search), findsOneWidget);
    expect(find.bySemanticsLabel('Search the docs, ⌘K'), findsOneWidget);
    await tester.tap(find.byType(AppSearchTrigger));
    expect(pressed, 1);
  });

  // QA round 6's tree check (A11Y-3): the trigger's node, `excludeSemantics`
  // over its frame, had neither the frame's tap nor its focus — a Tab stop
  // of Flutter's on every desktop page that no element stood for.
  testWidgets('the trigger is one node the browser\'s focus can be on: a '
      'button with its name, its tap and its focus', (tester) async {
    final semantics = tester.ensureSemantics();
    var pressed = 0;
    await pumpDesign(
      tester,
      Center(
        child: AppSearchTrigger(onPressed: () => pressed++, shortcut: '⌘K'),
      ),
      size: desktop,
    );
    final trigger = find.bySemanticsLabel('Search the docs, ⌘K');
    expect(
      tester.getSemantics(trigger),
      matchesSemantics(
        label: 'Search the docs, ⌘K',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel('Search the docs, ⌘K'));
    expect(pressed, 1);
    semantics.dispose();
  });

  testWidgets('a compact trigger is the search icon, with its tooltip', (
    tester,
  ) async {
    var pressed = 0;
    await pumpDesign(
      tester,
      Center(
        child: AppSearchTrigger(
          onPressed: () => pressed++,
          shortcut: '⌘K',
          compact: true,
        ),
      ),
    );
    expect(find.byType(IconButton), findsOneWidget);
    expect(find.text('⌘K'), findsNothing);
    await tester.tap(find.byTooltip('Search the docs'));
    expect(pressed, 1);
  });

  test('the shortcut is written the way the platform writes it', () {
    for (final (platform, written) in [
      (TargetPlatform.macOS, '⌘K'),
      (TargetPlatform.iOS, '⌘K'),
      (TargetPlatform.windows, 'Ctrl K'),
      (TargetPlatform.linux, 'Ctrl K'),
      (TargetPlatform.android, 'Ctrl K'),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      expect(AppKeyHint.command('K'), written, reason: platform.name);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  for (final reducedMotion in [true, false]) {
    final motion = reducedMotion ? 'reduced motion' : 'full motion';
    testWidgets('a palette page lies over the page on the design\'s scrim; '
        'the page stays mounted, and a tap on the scrim closes the palette '
        '($motion)', (tester) async {
      final removed = <Page<Object?>>[];
      await pumpDesign(
        tester,
        _Host(onRemoved: removed.add),
        size: desktop,
        reducedMotion: reducedMotion,
        scaffold: false,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byType(AppPalette), findsOneWidget);
      // The page beneath is there, and the same.
      expect(find.text('Page 1'), findsOneWidget);
      final barrier = tester.widget<ModalBarrier>(
        find.byType(ModalBarrier).last,
      );
      expect(barrier.color, AppColors.light.scrim);
      expect(barrier.dismissible, isTrue);

      // Floating on a desktop: centered, at most the sheets' width.
      final panel = tester.getRect(find.byType(AppPalette));
      expect(panel.width, AppTokens.sheetMaxWidth);
      expect(panel.center.dx, closeTo(desktop.width / 2, 1));
      expect(panel.top, greaterThan(AppTokens.spaceLg));

      await tester.tapAt(const Offset(20, 880));
      await tester.pumpAndSettle();
      expect(find.byType(AppPalette), findsNothing);
      expect(removed.single.key, const ValueKey('palette'));
      expect(find.text('Page 1'), findsOneWidget);
    });
  }

  for (final (size, text) in [(narrowPhone, 1.5), (phone, 1.0)]) {
    testWidgets('on a ${size.width.toInt()} wide phone, text at $text×, the '
        'palette runs edge to edge under the status bar', (tester) async {
      await pumpDesign(
        tester,
        const _Host(),
        size: size,
        textScale: text,
        scaffold: false,
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final panel = tester.getRect(find.byType(AppPalette));
      expect(panel.left, 0);
      expect(panel.width, size.width);
      expect(panel.top, 0);
      // No keyboard hints on a phone: a close button instead.
      expect(find.byTooltip('Close'), findsOneWidget);
      expect(find.text('esc'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  // QA 2026-09-28 #2: Tab took the focus to the page under the scrim, and
  // from there Esc no longer closed the palette.
  testWidgets('the palette keeps the focus: Tab goes round inside it, the '
      'page beneath cannot take it, and Esc closes it', (tester) async {
    final removed = <Page<Object?>>[];
    await pumpDesign(
      tester,
      _Host(onRemoved: removed.add),
      size: desktop,
      scaffold: false,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pump();

    bool inPalette() {
      final focus = FocusManager.instance.primaryFocus!;
      return find
          .ancestor(
            of: find.byElementPredicate((e) => e == focus.context),
            matching: find.byType(AppPalette),
          )
          .evaluate()
          .isNotEmpty;
    }

    expect(inPalette(), isTrue);
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(inPalette(), isTrue, reason: 'after ${i + 1} Tab(s)');
    }

    // Something beneath asks for the focus — as a navigator does a moment
    // after a route is added to it.
    Focus.of(tester.element(find.text('Open'))).requestFocus();
    await tester.pump();
    expect(inPalette(), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AppPalette), findsNothing);
    expect(removed.single.key, const ValueKey('palette'));
  });

  testWidgets('the palette keeps clear of the keyboard', (tester) async {
    await pumpDesign(tester, const _Host(), size: phone, scaffold: false);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final panel = tester.getRect(find.byType(AppPalette));
    expect(panel.bottom, lessThanOrEqualTo(phone.height - 300));
  });

  // QA 2026-09-28 #8: the field's name was the whole palette's words.
  testWidgets('the palette field is one node: a text field named by its '
      'label, also with something typed; the close key a button of its '
      'own', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpDesign(
      tester,
      AppPaletteInput(
        controller: TextEditingController(),
        hintText: 'Search the docs…',
        semanticsLabel: 'Search the docs',
        autofocus: false,
        onClose: () {},
      ),
      size: desktop,
    );

    final field = tester.getSemantics(find.byType(TextField));
    expect(field, isSemantics(label: 'Search the docs', isTextField: true));
    expect(field.childrenCount, 0);
    final close = tester.getSemantics(
      find.descendant(
        of: find.byTooltip('Close (Esc)'),
        matching: find.byType(InkWell),
      ),
    );
    expect(close, isSemantics(label: 'Close', isButton: true));
    expect(close.id, isNot(field.id));

    await tester.enterText(find.byType(TextField), 'cursor');
    await tester.pump();
    expect(
      tester.getSemantics(find.byType(TextField)),
      isSemantics(label: 'Search the docs', value: 'cursor', isTextField: true),
    );
    semantics.dispose();
  });

  testWidgets('the key hints read as keys, and the palette field as a '
      'search field', (tester) async {
    await pumpDesign(
      tester,
      Column(
        children: [
          const AppKeyHint('esc'),
          AppPaletteInput(
            controller: TextEditingController(),
            hintText: 'Search the docs…',
            semanticsLabel: 'Search the docs',
            autofocus: false,
            onClose: () {},
          ),
        ],
      ),
      size: desktop,
    );
    expect(find.text('esc'), findsNWidgets(2));
    expect(find.bySemanticsLabel('Search the docs'), findsWidgets);
    expect(find.byTooltip('Close (Esc)'), findsOneWidget);
  });
}
