import 'dart:io';

import 'package:docs_example/design/design.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// Text a reader can select — a docs page, a code block, a log line — is no
/// stop of the keyboard's. Flutter's `SelectionArea` is a Tab stop of its
/// own with no node in the semantics tree (`SelectableRegion`'s focus is
/// left out of it): QA round 6's tree check found Tab landing on nothing a
/// screen reader could say on the docs page, in every code block and in the
/// log line's sheet, the browser's focus left behind.
void main() {
  Widget between(Widget child) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      TextButton(onPressed: () {}, child: const Text('Before')),
      child,
      TextButton(onPressed: () {}, child: const Text('After')),
    ],
  );

  testWidgets('a code block is no Tab stop: Tab goes from the control before '
      'it to the one after, and Shift+Tab back', (tester) async {
    await pumpDesign(
      tester,
      between(const AppCodeBlock(code: 'final answer = 42;', copyable: false)),
      size: desktop,
    );
    FocusNode focusOf(String text) => Focus.of(tester.element(find.text(text)));
    focusOf('Before').requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      focusOf('After').hasPrimaryFocus,
      isTrue,
      reason: 'the focus on ${FocusManager.instance.primaryFocus}',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(
      focusOf('Before').hasPrimaryFocus,
      isTrue,
      reason: 'the focus on ${FocusManager.instance.primaryFocus}',
    );
  });

  group('a platform view under the area — the element a browser lays under '
      'selectable text for its context menu — is no Tab stop (QA round 7, '
      'N46)', () {
    // On the web `SelectableRegion` lays an `HtmlElementView` under its
    // text, and Flutter wraps the platform view in a focus node of its own,
    // made a frame or more after the area; off the web there is none. A
    // stand-in platform view plays it here, under the area's own node.
    Widget standIn({required bool inArea}) {
      final text = SizedBox(
        width: 240,
        height: 80,
        child: Stack(
          children: [
            Positioned.fill(
              child: PlatformViewLink(
                viewType: 'stand-in',
                onCreatePlatformView: _StandInController.new,
                surfaceFactory: (context, controller) => PlatformViewSurface(
                  controller: controller,
                  gestureRecognizers: const {},
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                ),
              ),
            ),
            const Text('Selectable text'),
          ],
        ),
      );
      return between(inArea ? AppSelectionArea(child: text) : text);
    }

    FocusNode focusOf(WidgetTester tester, String text) =>
        Focus.of(tester.element(find.text(text)));

    Future<FocusNode?> tabFromBefore(WidgetTester tester) async {
      focusOf(tester, 'Before').requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      return FocusManager.instance.primaryFocus;
    }

    testWidgets('the stand-in is a Tab stop outside an area, as the web\'s '
        'is under Flutter\'s own', (tester) async {
      await pumpDesign(tester, standIn(inArea: false), size: desktop);
      await tester.pump();
      final view = Focus.of(tester.element(find.byType(PlatformViewSurface)));
      expect(await tabFromBefore(tester), view);
    });

    testWidgets('under an `AppSelectionArea` Tab passes it by, both ways; it '
        'can still take the focus', (tester) async {
      await pumpDesign(tester, standIn(inArea: true), size: desktop);
      await tester.pump();
      await tester.pump();
      final view = Focus.of(tester.element(find.byType(PlatformViewSurface)));
      expect(view.skipTraversal, isTrue);
      expect(view.canRequestFocus, isTrue);

      expect(await tabFromBefore(tester), focusOf(tester, 'After'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, focusOf(tester, 'Before'));
    });
  });

  testWidgets('the pointer still selects it, and the keyboard selects all of '
      'it and copies', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpDesign(
      tester,
      between(const AppCodeBlock(code: 'final answer = 42;', copyable: false)),
      size: desktop,
    );

    // A click in the code: the area takes the keyboard for its selection.
    await tester.tapAt(
      tester.getCenter(find.textContaining('answer', findRichText: true)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(copied, 'final answer = 42;');
  });

  test('every selection area of lib is the design\'s (`AppSelectionArea`) — '
      'markdown_widget\'s own too: its blocks pass `selectable: false`', () {
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (path.endsWith('design/src/components/selection_area.dart')) continue;
      final source = file
          .readAsLinesSync()
          .map((line) => line.trimLeft().startsWith('//') ? '' : line)
          .join('\n');
      int lineOf(int offset) =>
          '\n'.allMatches(source.substring(0, offset)).length + 1;
      for (final area in RegExp(
        r'(?<![A-Za-z_.])SelectionArea\(',
      ).allMatches(source)) {
        found.add('$path:${lineOf(area.start)}');
      }
      // A MarkdownBlock or a MarkdownWidget is selectable by default,
      // through a SelectionArea of its own.
      for (final block in RegExp(
        r'(?<![A-Za-z_.])Markdown(Block|Widget)\(',
      ).allMatches(source)) {
        if (!_arguments(source, block.end).contains('selectable: false')) {
          found.add('$path:${lineOf(block.start)}');
        }
      }
    }
    expect(found, isEmpty);
  });
}

/// A platform view that is made as soon as it is laid out.
final class _StandInController extends PlatformViewController {
  new(this._params);

  final PlatformViewCreationParams _params;
  bool _made = false;

  @override
  int get viewId => _params.id;

  @override
  bool get awaitingCreation => !_made;

  @override
  Future<void> create({Size? size, Offset? position}) async {
    _made = true;
    _params.onPlatformViewCreated(_params.id);
  }

  @override
  Future<void> dispatchPointerEvent(PointerEvent event) async {}

  @override
  Future<void> clearFocus() async {}

  @override
  Future<void> dispose() async {}
}

/// The text of the argument list that starts at [start] in [source].
String _arguments(String source, int start) {
  var depth = 0;
  for (var i = start; i < source.length; i++) {
    final char = source[i];
    if ('([{'.contains(char)) depth++;
    if (')]}'.contains(char)) {
      if (depth == 0) return source.substring(start, i);
      depth--;
    }
  }
  return source.substring(start);
}
