import 'package:docs_example/design/design.dart';
import 'package:docs_example/design/markdown.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown_widget/markdown_widget.dart';

import 'harness.dart';

/// A page that uses everything the docs use: headings, prose, inline code,
/// links, both kinds of list, a wide table, callouts, fenced code, a rule.
const _page = r'''
# SyncEngine: Lifecycle and Services

`SyncEngine` pushes the outbox and pulls the changes of the other devices.
See [Conflict Resolution](./conflict-resolution.md#manual) before you pick a
strategy. Turkish letters fold both ways: *ışık* and **Iğdır**.

## Configuration

- `kind` — the entity name on the server
  - nested: the second level
    - and a third
- `pageSize` — how many rows a pull asks for

1. Queue the write.
2. Push when online.
3. Pull what changed.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `kind` | `String` | yes | Entity name on the server |
| `getUpdatedAt` | `DateTime Function(T)?` | no | Get `updatedAt` from the row; defaults to the `updatedAt` field, which every synced table has |

> **Important:** `fullResync()` does not accept a `kinds` parameter.

> Note: the service cursor `__full_resync__` is not reset.

> Before reading this guide, finish the Simple Cache guide.

### Starting it

```dart
final engine = SyncEngine(db: db, transport: transport, tables: [todoSync]);
await engine.sync(kinds: {'todos'});
```

```mermaid
flowchart LR
  A[Write locally] --> B[Queue to outbox]
```

---

That is all.
''';

Widget _markdown({ValueChanged<String>? onLink}) => Builder(
  builder: (context) => MarkdownBlock(
    data: _page,
    selectable: false,
    config: AppMarkdownStyle.of(context, onLinkTap: onLink ?? (_) {}),
    generator: AppMarkdownStyle.generator(),
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    for (final size in [narrowPhone, desktop]) {
      testWidgets('a docs page renders without overflow in ${brightness.name} '
          'at ${size.width.toInt()} wide', (tester) async {
        await pumpDesign(
          tester,
          _markdown(),
          brightness: brightness,
          size: size,
          scroll: true,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }

  // QA 2026-09-28 F1 / UI-4: the source's soft line breaks were drawn as
  // hard ones — ragged half-lines on 14 of the 17 pages.
  for (final size in [const Size(375, 812), desktop]) {
    testWidgets('a paragraph and a list item wrapped in the source flow to '
        'the column at ${size.width.toInt()} wide; a hard break and code '
        'keep their lines', (tester) async {
      const source =
          'A **case** is one feature you can do in the demo and\n'
          'explained by the sync log: the device that\n'
          'wrote it, and when.\n'
          '\n'
          '- the engine\'s cursor moves on\n'
          '  with every page it stores.\n'
          '\n'
          'Two spaces end this line  \n'
          'on purpose.\n'
          '\n'
          '```\n'
          'first line\n'
          'second line\n'
          '```\n';
      await pumpDesign(
        tester,
        Builder(
          builder: (context) => MarkdownBlock(
            data: source,
            selectable: false,
            config: AppMarkdownStyle.of(context),
            generator: AppMarkdownStyle.generator(),
          ),
        ),
        size: size,
        scroll: true,
      );
      await tester.pumpAndSettle();

      final texts = [
        for (final text in tester.widgetList<RichText>(find.byType(RichText)))
          text.text.toPlainText(),
      ];
      final paragraph = texts.firstWhere((text) => text.contains('A case'));
      expect(paragraph, isNot(contains('\n')));
      expect(
        paragraph,
        contains(
          'in the demo and explained by the sync log: the device that '
          'wrote it',
        ),
      );
      final item = texts.firstWhere((text) => text.contains('cursor'));
      expect(item, contains('moves on with every page'));
      // A hard break is still one.
      final broken = texts.firstWhere((text) => text.contains('Two spaces'));
      expect(broken, contains('\n'));
      // Code keeps its lines.
      expect(
        tester.widget<AppCodeBlock>(find.byType(AppCodeBlock)).code,
        contains('first line\nsecond line'),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fenced code becomes a code block with its language', (
    tester,
  ) async {
    await pumpDesign(tester, _markdown(), scroll: true);
    final blocks = tester
        .widgetList<AppCodeBlock>(find.byType(AppCodeBlock))
        .toList();
    expect(blocks.map((block) => block.language), ['dart', 'mermaid']);
    expect(blocks.first.code, contains('SyncEngine('));
  });

  testWidgets('code without a language — fenced or indented — is a plain '
      'code block, and nothing is printed about it', (tester) async {
    final printed = <String>[];
    final print = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add('$message');
    try {
      await pumpDesign(
        tester,
        Builder(
          builder: (context) => MarkdownBlock(
            data: '```\nplain text\n```\n\nThen:\n\n    indented code\n',
            selectable: false,
            config: AppMarkdownStyle.of(context),
            generator: AppMarkdownStyle.generator(),
          ),
        ),
        scroll: true,
      );
    } finally {
      debugPrint = print;
    }
    expect(printed, isEmpty);
    final blocks = tester
        .widgetList<AppCodeBlock>(find.byType(AppCodeBlock))
        .toList();
    expect(blocks.map((block) => block.language), [null, null]);
    expect(blocks.map((block) => block.code.trim()), [
      'plain text',
      'indented code',
    ]);
  });

  testWidgets('quotes become callouts, toned by their first word', (
    tester,
  ) async {
    await pumpDesign(tester, _markdown(), scroll: true);
    final callouts = tester
        .widgetList<AppCallout>(find.byType(AppCallout))
        .map((callout) => callout.tone)
        .toList();
    expect(callouts, [AppTone.caution, AppTone.info, null]);
  });

  testWidgets('tables sit in a frame that scrolls sideways', (tester) async {
    await pumpDesign(tester, _markdown(), size: narrowPhone, scroll: true);
    expect(find.byType(AppTableFrame), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppTableFrame),
        matching: find.byType(SingleChildScrollView),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a link hands its href to onLinkTap', (tester) async {
    final links = <String>[];
    await pumpDesign(tester, _markdown(onLink: links.add), scroll: true);
    await tester.tapOnText(find.textRange.ofSubstring('Conflict Resolution'));
    expect(links, ['./conflict-resolution.md#manual']);
  });

  test('a quote\'s tone comes from its first word', () {
    expect(AppMarkdownStyle.calloutTone('Important: x'), AppTone.caution);
    expect(AppMarkdownStyle.calloutTone('  Warning — x'), AppTone.caution);
    expect(AppMarkdownStyle.calloutTone('Note: x'), AppTone.info);
    expect(AppMarkdownStyle.calloutTone('Tip: x'), AppTone.positive);
    expect(AppMarkdownStyle.calloutTone('Danger: x'), AppTone.negative);
    expect(AppMarkdownStyle.calloutTone('Before reading…'), isNull);
  });

  test('the highlighter knows the docs\' languages, and no others', () {
    for (final fence in ['dart', 'yaml', 'yml', 'bash', 'sh', 'json', 'sql']) {
      expect(AppSyntax.languageOf(fence), isNotNull, reason: fence);
    }
    expect(AppSyntax.languageOf('mermaid'), isNull);
    expect(AppSyntax.languageOf(''), isNull);
    expect(AppSyntax.languageOf(null), isNull);
  });
}
