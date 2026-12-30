import 'dart:ui';

import 'package:docs_example/design/design.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart' show desktop;

/// A navigator driven by pages, the way the router drives the app's: a page
/// with two buttons, and — once "Opener" is pressed — a sheet or a dialog
/// over it, with a "Done" button that closes it.
class _Host extends StatefulWidget {
  const new({required this.dialog, required this.onGone});

  final bool dialog;

  /// The route's content was taken down: the route is gone.
  final VoidCallback onGone;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final content = _Content(onGone: widget.onGone);
    return Navigator(
      pages: [
        MaterialPage<void>(
          key: const ValueKey('page'),
          child: Scaffold(
            body: Column(
              children: [
                TextButton(onPressed: () {}, child: const Text('First')),
                const SizedBox(height: 200),
                TextButton(
                  onPressed: () => setState(() => _open = true),
                  child: const Text('Opener'),
                ),
              ],
            ),
          ),
        ),
        if (_open)
          widget.dialog
              ? AppDialog.page<void>(
                  key: const ValueKey('over'),
                  child: content,
                )
              : AppSheet.page<void>(
                  key: const ValueKey('over'),
                  child: content,
                ),
      ],
      onDidRemovePage: (_) => setState(() => _open = false),
    );
  }
}

class _Content extends StatefulWidget {
  const new({required this.onGone});

  final VoidCallback onGone;

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  @override
  void dispose() {
    widget.onGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    child: TextButton(
      onPressed: () => Navigator.of(context).maybePop(),
      child: const Text('Done'),
    ),
  );
}

/// [host] as the app shows a page, with a "Top" button above every route —
/// the view's first node, which the view gives the focus to when the
/// browser gives the page its focus back.
Future<void> _pump(WidgetTester tester, Widget host) async {
  tester.view
    ..physicalSize = desktop
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      builder: (context, child) => Material(
        child: Column(
          children: [
            TextButton(onPressed: () {}, child: const Text('Top')),
            Expanded(child: child!),
          ],
        ),
      ),
      home: host,
    ),
  );
}

void main() {
  FocusNode focusOf(WidgetTester tester, String label) =>
      Focus.of(tester.element(find.text(label)));

  /// What the browser does when the element with its focus goes with the
  /// route: the page has no focus.
  void pageLosesFocus(WidgetTester tester) =>
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.unfocused,
          direction: ViewFocusDirection.undefined,
        ),
      );

  /// What the browser does when the page asks for the focus again: the
  /// view hands it to the first node of the page.
  void pageGetsFocus(WidgetTester tester) =>
      tester.binding.handleViewFocusChanged(
        ViewFocusEvent(
          viewId: tester.view.viewId,
          state: ViewFocusState.focused,
          direction: ViewFocusDirection.forward,
        ),
      );

  for (final dialog in [false, true]) {
    final kind = dialog ? 'dialog' : 'sheet';

    testWidgets('a $kind gives the focus back to what opened it when the '
        'page lost it on the way — also after the browser handed it to the '
        "page's first node", (tester) async {
      var gone = false;
      await _pump(tester, _Host(dialog: dialog, onGone: () => gone = true));
      final opener = focusOf(tester, 'Opener')..requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      expect(opener.hasPrimaryFocus, isFalse);

      await tester.tap(find.text('Done'));
      await tester.pump();
      pageLosesFocus(tester);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus,
        FocusManager.instance.rootScope,
      );
      // Frame by frame until the route is gone and gave the focus back.
      for (var i = 0; i < 100 && !gone; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(gone, isTrue);
      expect(opener.hasPrimaryFocus, isTrue);

      // The page asked the browser for the focus; the browser's answer
      // sends the view to its first node, and the opener takes it back.
      pageGetsFocus(tester);
      await tester.pump();
      expect(opener.hasPrimaryFocus, isTrue);
      expect(focusOf(tester, 'Top').hasPrimaryFocus, isFalse);

      // Later, the page's focus coming back is none of the route's
      // business: the view gives it to its first node, and it stays there.
      await tester.pumpAndSettle();
      pageLosesFocus(tester);
      await tester.pump();
      pageGetsFocus(tester);
      await tester.pumpAndSettle();
      expect(focusOf(tester, 'Top').hasPrimaryFocus, isTrue);
      expect(opener.hasPrimaryFocus, isFalse);
    });

    testWidgets('a $kind leaves a focus the reader put somewhere while it '
        'closed where it is', (tester) async {
      await _pump(tester, _Host(dialog: dialog, onGone: () {}));
      final opener = focusOf(tester, 'Opener')..requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Done'));
      await tester.pump();
      final first = focusOf(tester, 'First')..requestFocus();
      await tester.pumpAndSettle();

      expect(first.hasPrimaryFocus, isTrue);
      expect(opener.hasPrimaryFocus, isFalse);
    });
  }
}
