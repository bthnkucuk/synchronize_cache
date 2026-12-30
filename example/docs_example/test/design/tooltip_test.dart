import 'dart:io';

import 'package:docs_example/design/design.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// QA round 4's N30 (and N25 in round 4): a tooltip that showed — or was
/// fading out — when its tab went out of sight stayed painted over the tab
/// on screen, and stayed "open": Flutter's root answers Esc by dismissing
/// the open tooltips (`WidgetsApp`, `RawTooltip.dismissAllToolTips()`), and
/// a tooltip whose tickers a hidden tab stopped never finishes, so Esc was
/// swallowed app-wide — no sheet, dialog or panel closed by it — until that
/// tab was shown again. [AppTooltip] ends its tooltip at once when its
/// tickers stop or the widget it points at moves.
void main() {
  const frame = Duration(milliseconds: 16);

  /// A window of two tabs as the app's are — an [IndexedStack], the hidden
  /// tab's tickers stopped — the first with a button under [tooltip], the
  /// second with a button that opens a dialog route.
  Widget tabs({
    required ValueNotifier<int> active,
    required Widget Function(Widget button) tooltip,
    ValueNotifier<double>? shift,
  }) => ValueListenableBuilder<int>(
    valueListenable: active,
    builder: (context, index, _) => IndexedStack(
      index: index,
      children: [
        TickerMode(
          enabled: index == 0,
          child: Align(
            alignment: Alignment.topLeft,
            child: ValueListenableBuilder<double>(
              valueListenable: shift ?? ValueNotifier(0),
              builder: (context, dx, child) => Padding(
                padding: EdgeInsets.only(left: 40 + dx, top: 40),
                child: child,
              ),
              child: tooltip(
                IconButton(
                  icon: const Icon(LucideIcons.trash2),
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
        TickerMode(
          enabled: index == 1,
          child: Center(
            child: Builder(
              builder: (context) => FilledButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      const AlertDialog(content: Text('The dialog')),
                ),
                child: const Text('Open the dialog'),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  /// A tooltip saying [message] on screen: its box is in the overlay —
  /// whether or not the widget it points at is out of sight, which is why
  /// offstage ones count.
  Finder showing(String message) => find.text(message, skipOffstage: false);

  /// Frames of 16 ms for [total], as a browser draws them: a fade needs
  /// several ticks.
  Future<void> frames(WidgetTester tester, Duration total) async {
    for (var at = Duration.zero; at < total; at += frame) {
      await tester.pump(frame);
    }
  }

  /// A mouse over the button, until its tooltip has shown: the wait of the
  /// theme (400 ms) and the fade in.
  Future<TestGesture> hover(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(tester.getCenter(find.byType(IconButton)));
    await frames(tester, const Duration(milliseconds: 700));
    expect(showing('Delete'), findsOneWidget, reason: 'the tooltip shows');
    return mouse;
  }

  /// The dialog of the second tab, opened and closed by Esc.
  Future<void> escClosesTheDialog(WidgetTester tester) async {
    await tester.tap(find.text('Open the dialog'));
    await tester.pumpAndSettle();
    expect(find.text('The dialog'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('The dialog'), findsNothing, reason: 'Esc closed it');
  }

  Widget app(Widget tooltip) =>
      DesignHarness(reducedMotion: false, home: Scaffold(body: tooltip));

  Widget appTooltip(Widget button) =>
      AppTooltip(message: 'Delete', child: button);

  group('AppTooltip', () {
    testWidgets('a tooltip showing when its tab goes out of sight ends at '
        'once: nothing painted over the other tab, and Esc closes a dialog '
        'there', (tester) async {
      final active = ValueNotifier(0);
      await tester.pumpWidget(app(tabs(active: active, tooltip: appTooltip)));
      await hover(tester);

      active.value = 1;
      await frames(tester, const Duration(milliseconds: 500));
      expect(showing('Delete'), findsNothing, reason: 'nothing painted');

      await escClosesTheDialog(tester);
    });

    testWidgets('also one that was fading out: a click elsewhere starts the '
        'fade, and the tab goes in the same frame', (tester) async {
      final active = ValueNotifier(0);
      await tester.pumpWidget(app(tabs(active: active, tooltip: appTooltip)));
      await hover(tester);

      // What a click on another row does: the press dismisses the tooltip —
      // its fade starts — and the tap opens the row, which hides the tab
      // before the fade has had a tick.
      expect(AppTooltip.dismissAll(), isTrue, reason: 'it showed');
      active.value = 1;
      await frames(tester, const Duration(milliseconds: 500));
      expect(showing('Delete'), findsNothing, reason: 'nothing painted');

      await escClosesTheDialog(tester);
    });

    testWidgets('and one that shows after its tab went out of sight — its '
        'wait ran out there', (tester) async {
      final active = ValueNotifier(0);
      await tester.pumpWidget(app(tabs(active: active, tooltip: appTooltip)));
      active.value = 1;
      await tester.pump();

      // With the accessibility tree on no pointer leaves the hidden tab: a
      // wait that ran out shows the tooltip there, on stopped tickers.
      final tooltip = tester.state<AppTooltipState>(
        find.byType(AppTooltip, skipOffstage: false),
      );
      tooltip.ensureTooltipVisible();
      await frames(tester, const Duration(milliseconds: 500));
      expect(showing('Delete'), findsNothing);

      await escClosesTheDialog(tester);
    });

    testWidgets('a tooltip ends when the widget it points at moves — the '
        'widget keeps its state', (tester) async {
      final active = ValueNotifier(0);
      final shift = ValueNotifier<double>(0);
      await tester.pumpWidget(
        app(tabs(active: active, shift: shift, tooltip: appTooltip)),
      );
      final button = find.byType(IconButton);
      final focus = Focus.of(tester.element(find.byIcon(LucideIcons.trash2)))
        ..requestFocus();
      await tester.pump();
      expect(focus.hasPrimaryFocus, isTrue);
      await hover(tester);

      shift.value = 200;
      await tester.pump();
      await tester.pump(frame);
      expect(showing('Delete'), findsNothing, reason: 'it moved');
      expect(
        Focus.of(tester.element(find.byIcon(LucideIcons.trash2))),
        same(focus),
        reason: 'the button is the same one, its focus kept',
      );
      expect(focus.hasPrimaryFocus, isTrue);
      expect(tester.getCenter(button).dx, greaterThan(200));
    });

    testWidgets('a widget that moved while its tooltip was not showing shows '
        'it again when hovered', (tester) async {
      final active = ValueNotifier(0);
      final shift = ValueNotifier<double>(0);
      await tester.pumpWidget(
        app(tabs(active: active, shift: shift, tooltip: appTooltip)),
      );
      final mouse = await hover(tester);

      // The pointer leaves: the tooltip goes as Flutter's does.
      await mouse.moveTo(const Offset(700, 500));
      await frames(tester, const Duration(milliseconds: 400));
      expect(showing('Delete'), findsNothing);

      shift.value = 200;
      await tester.pump();
      await mouse.moveTo(tester.getCenter(find.byType(IconButton)));
      await frames(tester, const Duration(milliseconds: 700));
      expect(showing('Delete'), findsOneWidget, reason: 'shown again');
      await frames(tester, const Duration(seconds: 1));
      expect(showing('Delete'), findsOneWidget, reason: 'and it stays');
    });

    testWidgets('the tab shown again: its tooltip shows again when hovered', (
      tester,
    ) async {
      final active = ValueNotifier(0);
      await tester.pumpWidget(app(tabs(active: active, tooltip: appTooltip)));
      final mouse = await hover(tester);
      active.value = 1;
      await frames(tester, const Duration(milliseconds: 500));
      expect(showing('Delete'), findsNothing);

      active.value = 0;
      await tester.pump();
      await mouse.moveTo(const Offset(700, 500));
      await frames(tester, const Duration(milliseconds: 400));
      await mouse.moveTo(tester.getCenter(find.byType(IconButton)));
      await frames(tester, const Duration(milliseconds: 700));
      expect(showing('Delete'), findsOneWidget);
    });

    testWidgets('it is Flutter\'s tooltip underneath: found by its message, '
        'and an icon button\'s is to a screen reader what IconButton\'s own '
        'tooltip is', (tester) async {
      final semantics = tester.ensureSemantics();
      Future<SemanticsData> said(Widget button) async {
        await pumpDesign(tester, Center(child: button));
        return tester.getSemantics(find.byTooltip('Delete')).getSemanticsData();
      }

      final own = await said(
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(LucideIcons.trash2),
          onPressed: () {},
        ),
      );
      final ours = await said(
        AppIconButton(
          tooltip: 'Delete',
          icon: const Icon(LucideIcons.trash2),
          onPressed: () {},
        ),
      );
      expect(ours.tooltip, 'Delete');
      expect(ours.tooltip, own.tooltip);
      expect(ours.label, own.label);
      expect(ours.flagsCollection, own.flagsCollection);
      expect(ours.actions, own.actions);
      expect(ours.rect, own.rect);

      // Excluded from the semantics, as the design's own buttons ask: still
      // found by its message.
      await pumpDesign(
        tester,
        Semantics(
          container: true,
          button: true,
          label: 'Maximize',
          child: const AppTooltip(
            message: 'Maximize',
            excludeFromSemantics: true,
            child: SizedBox.square(dimension: 44),
          ),
        ),
      );
      expect(find.byTooltip('Maximize'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Maximize')).tooltip,
        isEmpty,
      );
      semantics.dispose();
    });

    testWidgets('a tooltip that shows says its new words when its message '
        'changes — the status pill\'s reason', (tester) async {
      final message = ValueNotifier('Online');
      await pumpDesign(
        tester,
        Center(
          child: ValueListenableBuilder<String>(
            valueListenable: message,
            builder: (context, words, _) => AppTooltip(
              message: words,
              child: const SizedBox.square(dimension: 44),
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byType(AppTooltip)),
      );
      await frames(tester, const Duration(milliseconds: 700));
      expect(showing('Online'), findsOneWidget);

      message.value = 'Syncing, 2 waiting';
      await tester.pump();
      await tester.pump(frame);
      expect(showing('Online'), findsNothing);
      expect(showing('Syncing, 2 waiting'), findsOneWidget);
    });

    testWidgets('Esc dismisses a tooltip that shows — after whatever takes '
        'Esc on the way, as Flutter\'s app root does', (tester) async {
      var heard = 0;
      final takesEsc = ValueNotifier(false);
      final field = FocusNode(debugLabel: 'a field of its own');
      addTearDown(field.dispose);
      await pumpDesign(
        tester,
        Center(
          child: Focus(
            focusNode: field,
            onKeyEvent: (node, event) {
              if (!takesEsc.value ||
                  event is! KeyDownEvent ||
                  event.logicalKey != LogicalKeyboardKey.escape) {
                return KeyEventResult.ignored;
              }
              heard++;
              return KeyEventResult.handled;
            },
            child: const AppTooltip(
              message: 'Delete',
              child: SizedBox.square(dimension: 44),
            ),
          ),
        ),
      );
      field.requestFocus();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getCenter(find.byType(AppTooltip)),
      );
      await frames(tester, const Duration(milliseconds: 700));
      expect(showing('Delete'), findsOneWidget);

      // A field that takes Esc hears it first: the tooltip stays.
      takesEsc.value = true;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(tester, const Duration(milliseconds: 200));
      expect(heard, 1);
      expect(showing('Delete'), findsOneWidget);

      // Nothing takes it: the tooltip goes.
      takesEsc.value = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await frames(tester, const Duration(milliseconds: 200));
      expect(showing('Delete'), findsNothing);
    });

    testWidgets('it changes nothing of what a tap hits: a detector behind '
        'the button waits for nothing and gets nothing', (tester) async {
      var front = 0;
      var behind = 0;
      await pumpDesign(
        tester,
        Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => behind++,
                onDoubleTap: () => behind++,
              ),
            ),
            Center(
              child: AppIconButton(
                tooltip: 'Delete',
                icon: const Icon(LucideIcons.trash2),
                onPressed: () => front++,
              ),
            ),
          ],
        ),
      );
      await tester.tap(find.byTooltip('Delete'));
      expect(front, 1, reason: 'at once: no double tap behind to wait for');
      await tester.pumpAndSettle();
      expect(behind, 0);
    });
  });

  // Every tooltip of the app is the design's: one of Flutter's own would get
  // stuck on a tab out of sight again.
  test('every tooltip in lib is an AppTooltip: no Tooltip, RawTooltip or '
      'IconButton tooltip of Flutter\'s outside the design\'s own', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      if (file.path.endsWith('.g.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (path == 'lib/design/src/components/tooltip.dart') continue;
      // The code, not what its comments say of it.
      final source = file
          .readAsLinesSync()
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final call in RegExp(
        r'(?<![A-Za-z_.])(Raw)?Tooltip\(',
      ).allMatches(source)) {
        found.add('$path: ${call[0]}');
      }
      for (final call in RegExp(
        r'(?<![A-Za-z_])(IconButton(\.\w+)?|ButtonSegment)\(',
      ).allMatches(source)) {
        final arguments = _topLevelNames(source, call.end);
        if (!arguments.contains('tooltip')) continue;
        // A segmented button builds each segment's tooltip itself: the
        // priorities of the todo's Edit sheet, a route over the page.
        if (call[1] == 'ButtonSegment' &&
            path == 'lib/features/todos/widgets/todo_form.dart') {
          continue;
        }
        found.add('$path: ${call[1]}(tooltip: …)');
      }
    }
    expect(found, isEmpty);
  });

  // TT-1, the Flutter issue: Flutter's own tooltip, in a subtree whose
  // tickers stop while it shows or fades, never finishes — it stays painted
  // and it swallows every Esc of the app. This pins Flutter's behaviour
  // (3.47.3): once it fails, Flutter has fixed it, and [AppTooltip]'s
  // ending on stopped tickers may go (the moving widget's rule stays).
  testWidgets('upstream (TT-1): Flutter\'s Tooltip left fading in a subtree '
      'whose tickers stopped stays painted and swallows Esc', (tester) async {
    final active = ValueNotifier(0);
    await tester.pumpWidget(
      app(
        tabs(
          active: active,
          tooltip: (button) => Tooltip(message: 'Delete', child: button),
        ),
      ),
    );
    final mouse = await hover(tester);
    Tooltip.dismissAllToolTips();
    active.value = 1;
    await frames(tester, const Duration(seconds: 1));
    expect(
      showing('Delete'),
      findsOneWidget,
      reason: 'still painted, though its button is out of sight',
    );

    await tester.tap(find.text('Open the dialog'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.text('The dialog'),
      findsOneWidget,
      reason: 'Esc went to the tooltip that cannot finish, not the dialog',
    );
    expect(Tooltip.dismissAllToolTips(), isTrue, reason: 'still "open"');

    // Showing the tab again lets it finish (the pointer elsewhere, so that
    // no hover shows it again).
    Navigator.of(tester.element(find.text('The dialog'))).pop();
    await mouse.moveTo(const Offset(700, 500));
    active.value = 0;
    await tester.pumpAndSettle();
    expect(showing('Delete'), findsNothing);
    expect(Tooltip.dismissAllToolTips(), isFalse);
  });
}

/// The names of the named arguments of the call whose argument list starts
/// at [start] in [source] — the ones at its own level.
Set<String> _topLevelNames(String source, int start) {
  final names = <String>{};
  var depth = 0;
  var argument = StringBuffer();
  void flush() {
    final name = RegExp(r'^\s*(\w+)\s*:').firstMatch(argument.toString());
    if (name != null) names.add(name[1]!);
    argument = StringBuffer();
  }

  for (var i = start; i < source.length; i++) {
    final char = source[i];
    if ('([{'.contains(char)) depth++;
    if (')]}'.contains(char)) {
      if (depth == 0) break;
      depth--;
    }
    if (char == ',' && depth == 0) {
      flush();
      continue;
    }
    argument.write(char);
  }
  flush();
  return names;
}
