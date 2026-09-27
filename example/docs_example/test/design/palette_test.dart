import 'package:docs_example/design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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

  testWidgets('the palette keeps clear of the keyboard', (tester) async {
    await pumpDesign(tester, const _Host(), size: phone, scaffold: false);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final panel = tester.getRect(find.byType(AppPalette));
    expect(panel.bottom, lessThanOrEqualTo(phone.height - 300));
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
