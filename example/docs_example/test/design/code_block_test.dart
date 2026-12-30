import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown_widget/markdown_widget.dart' show highLightSpans;
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

import 'harness.dart';

/// `AppCodeBlock` highlights a piece of code once for the whole app: built
/// again — scrolled back into view, measured ahead by a sliver list, shown
/// in the other theme — it finds its highlighting in the app's cache.
void main() {
  String code(int n) =>
      'final class Block$n {\n'
      '  // Block $n of a long page.\n'
      '  final String name = "block $n";\n'
      '  int get size => $n;\n'
      '}\n';

  testWidgets('a block built twice is highlighted once', (tester) async {
    final block = AppCodeBlock(code: code(1), language: 'dart');
    await pumpDesign(tester, block);
    final runs = AppSyntax.highlighterRuns;

    await pumpDesign(tester, const SizedBox.shrink());
    await pumpDesign(tester, block);
    expect(AppSyntax.highlighterRuns, runs, reason: 'mounted again');

    await pumpDesign(tester, block, brightness: Brightness.dark);
    expect(AppSyntax.highlighterRuns, runs, reason: 'in the other theme');
  });

  testWidgets('a long list of blocks, measured ahead and scrolled through '
      'and back, highlights each block once', (tester) async {
    const count = 40;
    final base = AppSyntax.highlighterRuns;
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await pumpDesign(
      tester,
      SuperListView.builder(
        controller: controller,
        extentPrecalculationPolicy: _Everything(),
        itemCount: count,
        itemBuilder: (context, index) => Padding(
          padding: const EdgeInsets.all(8),
          child: AppCodeBlock(code: code(100 + index), language: 'dart'),
        ),
      ),
    );
    Future<void> throughAndBack() async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var y = 0.0; y < controller.position.maxScrollExtent; y += 300) {
        controller.jumpTo(y);
        await tester.pump();
      }
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();
      controller.jumpTo(0);
      await tester.pump();
      await tester.pump();
    }

    await throughAndBack();
    final first = AppSyntax.highlighterRuns - base;
    expect(first, lessThanOrEqualTo(count));
    await throughAndBack();
    await throughAndBack();
    debugPrint(
      'Highlighter runs for $count blocks, through and back three times: '
      '${AppSyntax.highlighterRuns - base}',
    );
    expect(AppSyntax.highlighterRuns - base, first);
  });

  testWidgets('the cached highlighting colors every token as the '
      'highlighter does', (tester) async {
    const samples = {
      'dart': '''
@override
Future<void> sync({Set<String>? kinds}) async {
  final pending = await outbox.take(100); // oldest first
  if (pending.isEmpty) return;
  print('pushing \${pending.length} changes, r'raw'');
}''',
      'yaml': 'dependencies:\n  drift: ^2.35.0 # the database\n  flag: true',
      'json': '{"id": "42", "done": false, "tags": [1, 2.5, null]}',
      'bash': r'fvm dart run build_runner build --delete-conflicting-outputs',
      'sql': "SELECT * FROM todos WHERE updated_at > ? AND title LIKE '%a%';",
    };
    for (final brightness in Brightness.values) {
      for (final MapEntry(key: language, value: code) in samples.entries) {
        await pumpDesign(
          tester,
          AppCodeBlock(code: code, language: language),
          brightness: brightness,
        );
        final context = tester.element(find.byType(AppCodeBlock));
        final expected = _tokens(
          highLightSpans(
            code,
            language: language,
            theme: AppSyntax.theme(AppColors.of(context)),
            textStyle: AppTypography.of(context).code,
          ),
        );
        final text = tester.widget<RichText>(
          find.descendant(
            of: find.byType(AppCodeBlock),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RichText && widget.text.toPlainText() == code,
            ),
          ),
        );
        final shown = (text.text as TextSpan).children!.single as TextSpan;
        expect(
          _tokens(shown.children!),
          expected,
          reason: '$language, ${brightness.name}',
        );
      }
    }
  });

  testWidgets('after a switch of theme, the code has the new theme\'s '
      'colors', (tester) async {
    await pumpDesign(tester, AppCodeBlock(code: code(7), language: 'dart'));
    Color? keywordColor() {
      final text = tester.widget<RichText>(
        find.descendant(
          of: find.byType(AppCodeBlock),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is RichText &&
                widget.text.toPlainText().contains('final class'),
          ),
        ),
      );
      Color? found;
      text.text.visitChildren((span) {
        if (span is TextSpan && span.text == 'final') {
          found = span.style?.color;
          return false;
        }
        return true;
      });
      return found;
    }

    expect(keywordColor(), AppColors.light.infoText);
    // The app animates a change of theme: the palettes in between are
    // built frame by frame.
    await pumpDesign(
      tester,
      AppCodeBlock(code: code(7), language: 'dart'),
      brightness: Brightness.dark,
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(keywordColor(), AppColors.dark.infoText);
  });

  testWidgets('the highlighter is a part of its own: on a first visit the '
      'code is in plain ink until it is there, then in its colors — the '
      'same text, at the same size', (tester) async {
    AppCodeBlock.debugForgetHighlighter();
    final block = AppCodeBlock(code: code(9), language: 'dart');
    await pumpDesign(tester, block);

    RichText text() => tester.widget<RichText>(
      find.descendant(
        of: find.byType(AppCodeBlock),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText &&
              widget.text.toPlainText().contains('final class'),
        ),
      ),
    );
    Set<Color?> inks() {
      final found = <Color?>{};
      text().text.visitChildren((span) {
        if (span is TextSpan && (span.text?.trim().isNotEmpty ?? false)) {
          found.add(span.style?.color);
        }
        return true;
      });
      return found;
    }

    final plain = text().text.toPlainText();
    final size = tester.getSize(find.byType(AppCodeBlock));
    expect(inks(), {null}, reason: 'plain: the ink of the block itself');

    // The highlighter arrives: on the VM, `loadLibrary` completes on the
    // next turn of the event loop — a timer.
    await tester.pump(Duration.zero);
    await tester.pump();
    expect(inks(), contains(AppColors.light.infoText));
    expect(text().text.toPlainText(), plain);
    expect(tester.getSize(find.byType(AppCodeBlock)), size);
  });

  testWidgets('a block the highlighter has nothing to say about — a stack '
      'trace, a mermaid chart — does not download it', (tester) async {
    AppCodeBlock.debugForgetHighlighter();
    await pumpDesign(
      tester,
      const Column(
        children: [
          AppCodeBlock(code: 'at main (main.dart:1:1)', title: 'Stack trace'),
          AppCodeBlock(code: 'flowchart LR\n  A --> B', language: 'mermaid'),
        ],
      ),
    );
    await tester.pump(Duration.zero);

    // Had they asked for it, it would be there by now: a block in Dart
    // built after them still starts in plain ink.
    final runs = AppSyntax.highlighterRuns;
    await pumpDesign(tester, AppCodeBlock(code: code(11), language: 'dart'));
    expect(AppSyntax.highlighterRuns, runs);
    await tester.pump(Duration.zero);
    await tester.pump();
    expect(AppSyntax.highlighterRuns, runs + 1);
  });

  group('the header runs the whole width of the block', () {
    // One line far wider than any window: the code scrolls sideways under
    // the header, and the header stays as wide as the block.
    final line = 'dependencies: ${'drift_flutter_and_friends: any ' * 40}';
    Finder copyButton() => find.ancestor(
      of: find.byIcon(LucideIcons.copy),
      matching: find.byWidgetPredicate(
        (widget) => widget is IconButton || widget is TextButton,
      ),
    );

    for (final size in [narrowPhone, desktop]) {
      for (final title in [null, 'pubspec.yaml']) {
        testWidgets('${size.width.toInt()} wide'
            '${title == null ? '' : ', with a file name'}: the stamp at its '
            'start, Copy at its end', (tester) async {
          await pumpDesign(
            tester,
            AppCodeBlock(code: line, language: 'yaml', title: title),
            size: size,
            scroll: true,
          );
          final block = tester.getRect(find.byType(AppCodeBlock));
          final stamp = tester.getRect(find.byType(AppStamp));
          final copy = tester.getRect(copyButton());
          // Inside the block's outline, then the header's own padding.
          const outline = AppTokens.borderWidth;
          expect(
            stamp.left,
            moreOrLessEquals(block.left + outline + AppTokens.spaceSmPlus),
          );
          expect(
            copy.right,
            moreOrLessEquals(block.right - outline - AppTokens.spaceXs),
          );
          expect(copy.left, greaterThan(stamp.right));
          if (title != null) {
            final name = tester.getRect(find.text(title));
            expect(name.left, greaterThan(stamp.right));
            expect(name.right, lessThanOrEqualTo(copy.left));
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}

final class _Everything extends ExtentPrecalculationPolicy {
  @override
  bool shouldPrecalculateExtents(ExtentPrecalculationContext context) => true;
}

/// [spans] as the text of each run and the style it is drawn in — inherited
/// styles merged in, neighbours of one style joined — however the spans
/// nest.
List<(String, TextStyle?)> _tokens(List<InlineSpan> spans) {
  final tokens = <(String, TextStyle?)>[];
  void read(InlineSpan span, TextStyle? inherited) {
    if (span is! TextSpan) return;
    final style = inherited == null ? span.style : inherited.merge(span.style);
    final text = span.text;
    if (text != null && text.isNotEmpty) {
      if (tokens.isNotEmpty && tokens.last.$2 == style) {
        tokens.last = (tokens.last.$1 + text, style);
      } else {
        tokens.add((text, style));
      }
    }
    for (final child in span.children ?? const <InlineSpan>[]) {
      read(child, style);
    }
  }

  for (final span in spans) {
    read(span, null);
  }
  return tokens;
}
