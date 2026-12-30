import 'package:docs_example/design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';
import 'window_fixtures.dart';

const _body = Key('body');
const _frame = ValueKey<String>('app-window-frame');

/// The window as the demo's layout draws it: the device and user pills,
/// the online stamp, twelve tabs, both navigations.
Widget _window({
  bool maximized = false,
  ValueChanged<bool>? onMaximizedChanged,
  VoidCallback? onClose,
  List<Widget>? leading,
  Widget body = const SizedBox.expand(key: _body),
  bool? collapsed,
  bool scopeToasts = true,
}) => AppWindow(
  title: 'Todo sync',
  logo: const AppLogo.mark(size: 24),
  leading:
      leading ??
      [
        const AppStamp('Pixel 8', icon: LucideIcons.smartphone),
        ActionChip(
          avatar: const Icon(LucideIcons.userRound),
          label: const Text('ayse'),
          onPressed: () {},
        ),
      ],
  trailing: const [
    AppStamp('Online', tone: AppTone.positive, icon: LucideIcons.wifi),
  ],
  maximized: maximized,
  onMaximizedChanged: onMaximizedChanged,
  onClose: onClose,
  closeTooltip: 'Back to the site',
  scopeToasts: scopeToasts,
  tabStrip: AppTabStrip(
    tabs: demoTabs(),
    activeId: 'todo:7',
    onSelect: (_) {},
    onClose: (_) {},
  ),
  sidebar: AppSidebar(
    sections: demoSections,
    selectedId: 'todos',
    onSelected: (_) {},
    collapsed: collapsed,
  ),
  bottomBar: AppWindowBottomBar(
    items: demoItems,
    selectedId: 'todos',
    onSelected: (_) {},
  ),
  body: body,
);

Rect _frameRect(WidgetTester tester) => tester.getRect(find.byKey(_frame));

BoxDecoration _frameDecoration(WidgetTester tester) =>
    tester
            .widget<DecoratedBox>(
              find
                  .descendant(
                    of: find.byKey(_frame),
                    matching: find.byType(DecoratedBox),
                  )
                  .first,
            )
            .decoration
        as BoxDecoration;

/// Shows the toast and lets zentoast's entrance finish.
Future<void> _showToast(WidgetTester tester, String button) async {
  await tester.tap(find.text(button));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

/// Lets every toast time out and every zentoast timer run.
Future<void> _finishToasts(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(seconds: 2));
  }
  await tester.pumpAndSettle();
}

class _Counter extends StatefulWidget {
  const new();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => setState(() => _count++),
      child: Text('Count $_count'),
    ),
  );
}

void main() {
  for (final brightness in Brightness.values) {
    group('in ${brightness.name}:', () {
      for (final size in [narrowPhone, phone]) {
        testWidgets('${size.width.toInt()} wide is a phone: 8 px of page '
            'around, the bottom bar, the pills on a second line', (
          tester,
        ) async {
          await pumpDesign(
            tester,
            _window(),
            size: size,
            brightness: brightness,
          );
          expect(tester.takeException(), isNull);
          expect(
            _frameRect(tester),
            Rect.fromLTWH(
              AppTokens.spaceSm,
              AppTokens.spaceSm,
              size.width - 2 * AppTokens.spaceSm,
              size.height - 2 * AppTokens.spaceSm,
            ),
          );
          expect(find.byType(AppWindowBottomBar), findsOneWidget);
          expect(find.byType(AppSidebar), findsNothing);
          expect(
            tester.getTopLeft(find.text('PIXEL 8')).dy,
            greaterThan(tester.getBottomLeft(find.text('Todo sync')).dy),
          );
          // Every pill is on the second line: the leading ones at its
          // start, the stamp at its end; the name keeps the first line.
          expect(
            tester.getCenter(find.text('ONLINE')).dy,
            closeTo(tester.getCenter(find.text('PIXEL 8')).dy, 2),
          );
          expect(
            tester.getRect(find.text('ONLINE')).right,
            greaterThan(_frameRect(tester).center.dx),
          );
          expect(tester.getSize(find.text('Todo sync')).width, greaterThan(40));
          expect(
            tester.getRect(find.byType(AppWindowBottomBar)).bottom,
            _frameRect(tester).bottom - AppTokens.borderWidth,
          );
        });
      }

      // iOS round, 2026-10-01: on an iPhone the keyboard lifted the bottom
      // bar above itself — the window is in the page's Scaffold, which
      // shrinks it — and the search tab had 29 pt left between its kind
      // chips and the bar.
      testWidgets('on a phone the keyboard covers the bottom bar, as it '
          "covers a phone's own tab bar: the body keeps the room above it", (
        tester,
      ) async {
        await pumpDesign(
          tester,
          _window(),
          size: phone,
          brightness: brightness,
        );
        final withBar = tester.getRect(find.byKey(_body));
        expect(find.byType(AppWindowBottomBar), findsOneWidget);

        tester.view.viewInsets = const FakeViewPadding(bottom: 336);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(AppWindowBottomBar), findsNothing);
        expect(
          tester.getRect(find.byKey(_body)).bottom,
          _frameRect(tester).bottom - AppTokens.borderWidth,
          reason: 'the body reaches the window frame, above the keyboard',
        );
        expect(
          _frameRect(tester).bottom,
          phone.height - 336 - AppTokens.spaceSm,
        );

        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(find.byType(AppWindowBottomBar), findsOneWidget);
        expect(tester.getRect(find.byKey(_body)), withBar);
      });

      testWidgets('900 wide is a tablet: 16 px around, the sidebar as a '
          'rail', (tester) async {
        await pumpDesign(
          tester,
          _window(),
          size: tablet,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        expect(
          _frameRect(tester),
          Rect.fromLTWH(
            AppTokens.spaceMd,
            AppTokens.spaceMd,
            tablet.width - 2 * AppTokens.spaceMd,
            tablet.height - 2 * AppTokens.spaceMd,
          ),
        );
        expect(find.byType(AppWindowBottomBar), findsNothing);
        expect(
          tester.getSize(find.byType(AppSidebar)).width,
          AppTokens.windowRailWidth,
        );
        // The rail, its ink rule, then the tabs and the body.
        expect(
          tester.getRect(find.byKey(_body)).left,
          AppTokens.spaceMd +
              AppTokens.borderWidth +
              AppTokens.windowRailWidth +
              AppTokens.borderWidth,
        );
        // Everything in one line: the pills by the name.
        expect(
          tester.getCenter(find.text('PIXEL 8')).dy,
          closeTo(tester.getCenter(find.text('Todo sync')).dy, 2),
        );
      });

      testWidgets('1440 wide is a desktop: the sidebar open, the window '
          '1280 wide and centered', (tester) async {
        await pumpDesign(
          tester,
          _window(),
          size: desktop,
          brightness: brightness,
        );
        expect(tester.takeException(), isNull);
        const left = (1440 - AppTokens.windowMaxWidth) / 2;
        expect(
          _frameRect(tester),
          Rect.fromLTWH(
            left,
            AppTokens.spaceLg,
            AppTokens.windowMaxWidth,
            desktop.height - 2 * AppTokens.spaceLg,
          ),
        );
        expect(
          tester.getSize(find.byType(AppSidebar)).width,
          AppTokens.windowSidebarWidth,
        );
        expect(find.byType(AppWindowBottomBar), findsNothing);
        final body = tester.getRect(find.byKey(_body));
        expect(
          body.left,
          left +
              AppTokens.borderWidth +
              AppTokens.windowSidebarWidth +
              AppTokens.borderWidth,
        );
        expect(body.right, left + AppTokens.windowMaxWidth - 2);
        // The window is raised: an ink outline and a 6 px hard shadow.
        final decoration = _frameDecoration(tester);
        expect(decoration.boxShadow, hasLength(1));
        expect(
          decoration.boxShadow!.single.offset,
          const Offset(AppTokens.shadowLg, AppTokens.shadowLg),
        );
      });
    });
  }

  for (final size in [narrowPhone, phone, tablet, desktop]) {
    testWidgets('${size.width.toInt()} wide with text at 1.5×: nothing '
        'overflows', (tester) async {
      await pumpDesign(tester, _window(), size: size, textScale: 1.5);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a short window scrolls its navigation instead of '
      'overflowing', (tester) async {
    await pumpDesign(tester, _window(), size: const Size(900, 360));
    expect(tester.takeException(), isNull);
    await pumpDesign(
      tester,
      _window(collapsed: false),
      size: const Size(1100, 380),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('maximize asks for the whole viewport, restore gives it back, '
      'close says so', (tester) async {
    final asked = <bool>[];
    var closed = 0;
    await pumpDesign(
      tester,
      _window(onMaximizedChanged: asked.add, onClose: () => closed++),
      size: desktop,
    );
    await tester.tap(find.byTooltip('Maximize'));
    await tester.tap(find.byTooltip('Back to the site'));
    await tester.pump();
    expect(asked, [true]);
    expect(closed, 1);

    await pumpDesign(
      tester,
      _window(maximized: true, onMaximizedChanged: asked.add, onClose: () {}),
      size: desktop,
    );
    expect(find.byTooltip('Maximize'), findsNothing);
    await tester.tap(find.byTooltip('Restore'));
    await tester.pump();
    expect(asked, [true, false]);
  });

  testWidgets('a window button whose callback is null is not drawn', (
    tester,
  ) async {
    await pumpDesign(tester, _window(), size: desktop);
    expect(find.byTooltip('Maximize'), findsNothing);
    expect(find.byTooltip('Restore'), findsNothing);
    expect(find.byTooltip('Back to the site'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a double click on the title bar maximizes; a pill in the bar '
      'still answers its tap at once', (tester) async {
    final asked = <bool>[];
    var user = 0;
    await pumpDesign(
      tester,
      _window(
        onMaximizedChanged: asked.add,
        leading: [
          ActionChip(label: const Text('ayse'), onPressed: () => user++),
        ],
      ),
      size: desktop,
    );
    await tester.tap(find.text('ayse'));
    // No wait for a second tap: the pill is not under the bar's double
    // click.
    await tester.pump();
    expect(user, 1);

    await tester.tap(find.text('Todo sync'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(find.text('Todo sync'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(asked, [true]);
  });

  testWidgets('maximized, the window reaches the edges, drops its outline '
      'and shadow, and keeps the safe areas inside', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    await pumpDesign(
      tester,
      _window(maximized: true, onMaximizedChanged: (_) {}),
      size: phone,
    );
    expect(tester.takeException(), isNull);
    expect(_frameRect(tester), Offset.zero & phone);
    expect(_frameDecoration(tester).boxShadow, isNull);
    expect(_frameDecoration(tester).border, isNull);
    expect(
      tester.getTopLeft(find.text('Todo sync')).dy,
      greaterThanOrEqualTo(47),
    );
    expect(
      tester.getRect(find.byType(AppWindowBottomBar)).bottom,
      phone.height - 34,
    );

    // Not maximized, it stands inside the safe area.
    await pumpDesign(tester, _window(onMaximizedChanged: (_) {}), size: phone);
    expect(
      _frameRect(tester),
      Rect.fromLTRB(
        AppTokens.spaceSm,
        AppTokens.spaceSm + 47,
        phone.width - AppTokens.spaceSm,
        phone.height - AppTokens.spaceSm - 34,
      ),
    );
  });

  testWidgets('the body sees the window as its world: its own size, no '
      'safe-area padding, the window\'s size class', (tester) async {
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 30);
    late Size seen;
    late EdgeInsets padding;
    AppWindowSize? size;
    await pumpDesign(
      tester,
      _window(
        body: SizedBox.expand(
          key: _body,
          child: Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              padding = MediaQuery.paddingOf(context);
              size = AppWindow.sizeOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
      size: desktop,
    );
    expect(seen, tester.getSize(find.byKey(_body)));
    expect(padding, EdgeInsets.zero);
    expect(size, AppWindowSize.expanded);

    AppWindowSize? outside = AppWindowSize.compact;
    await pumpDesign(
      tester,
      Builder(
        builder: (context) {
          outside = AppWindow.sizeOf(context);
          return const SizedBox.shrink();
        },
      ),
    );
    expect(outside, isNull);
  });

  testWidgets('the body keeps its state through resizes and a maximize', (
    tester,
  ) async {
    final maximized = ValueNotifier(false);
    addTearDown(maximized.dispose);
    await pumpDesign(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: maximized,
        builder: (context, value, _) => _window(
          maximized: value,
          onMaximizedChanged: (next) => maximized.value = next,
          body: const _Counter(),
        ),
      ),
      size: phone,
    );
    await tester.tap(find.text('Count 0'));
    await tester.pump();
    expect(find.text('Count 1'), findsOneWidget);

    tester.view.physicalSize = desktop;
    await tester.pumpAndSettle();
    expect(find.byType(AppSidebar), findsOneWidget);
    expect(find.text('Count 1'), findsOneWidget);

    tester.view.physicalSize = tablet;
    await tester.pumpAndSettle();
    expect(find.text('Count 1'), findsOneWidget);

    await tester.tap(find.byTooltip('Maximize'));
    await tester.pumpAndSettle();
    expect(maximized.value, isTrue);
    expect(_frameRect(tester), Offset.zero & tablet);
    expect(find.text('Count 1'), findsOneWidget);

    tester.view.physicalSize = narrowPhone;
    await tester.pumpAndSettle();
    expect(find.byType(AppWindowBottomBar), findsOneWidget);
    expect(find.text('Count 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a toast shown from the window appears over its body — from '
      'the body and from a pill in the title bar', (tester) async {
    await pumpDesign(
      tester,
      _window(
        leading: [
          Builder(
            builder: (context) => ActionChip(
              label: const Text('Pill'),
              onPressed: () => AppToast.show(context, 'From the pill'),
            ),
          ),
        ],
        body: SizedBox.expand(
          key: _body,
          child: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => AppToast.show(context, 'Synced'),
                child: const Text('Show'),
              ),
            ),
          ),
        ),
      ),
      size: desktop,
    );
    final body = tester.getRect(find.byKey(_body));

    await _showToast(tester, 'Show');
    var toast = tester.getRect(find.byType(AppToastCard));
    expect(
      body.contains(toast.topLeft) && body.contains(toast.bottomRight),
      isTrue,
    );
    expect(toast.right, closeTo(body.right - AppTokens.spaceLg, 1));
    await _finishToasts(tester);

    await _showToast(tester, 'Pill');
    toast = tester.getRect(find.byType(AppToastCard));
    expect(
      body.contains(toast.topLeft) && body.contains(toast.bottomRight),
      isTrue,
    );
    await _finishToasts(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with scopeToasts off, its toasts go to the site\'s corner', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      _window(
        scopeToasts: false,
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => AppToast.show(context, 'Synced'),
              child: const Text('Show'),
            ),
          ),
        ),
      ),
      size: desktop,
    );
    await _showToast(tester, 'Show');
    expect(
      tester.getRect(find.byType(AppToastCard)).right,
      closeTo(desktop.width - AppTokens.spaceLg, 1),
    );
    await _finishToasts(tester);
  });

  testWidgets('right to left, the name is at the right and the window '
      'buttons at the left', (tester) async {
    await pumpDesign(
      tester,
      Directionality(
        textDirection: TextDirection.rtl,
        child: _window(onMaximizedChanged: (_) {}, onClose: () {}),
      ),
      size: desktop,
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getCenter(find.text('Todo sync')).dx,
      greaterThan(desktop.width / 2),
    );
    expect(
      tester.getCenter(find.byTooltip('Back to the site')).dx,
      lessThan(desktop.width / 2),
    );
  });

  testWidgets('the window buttons take the keyboard: a focus ring, Enter '
      'presses', (tester) async {
    final asked = <bool>[];
    await pumpDesign(
      tester,
      AppWindow(
        title: 'Todo sync',
        onMaximizedChanged: asked.add,
        onClose: () {},
        body: const SizedBox.expand(),
      ),
      size: desktop,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final ring = find.descendant(
      of: find.byTooltip('Maximize'),
      matching: find.byWidgetPredicate((widget) {
        if (widget is! Container) return false;
        final decoration = widget.foregroundDecoration;
        return decoration is BoxDecoration &&
            decoration.border is Border &&
            (decoration.border! as Border).top.color == AppColors.light.focus;
      }),
    );
    expect(ring, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(asked, [true]);
  });
}
