import 'package:docs_example/design/design.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:search_engine/search_engine.dart';

import 'harness.dart';

void _noop() {}

void _onChecked(bool? value) {}

const _long =
    'A title long enough to wrap on a phone and then some: the item '
    'changed here and on another device, and nothing is lost while you '
    'decide which version to keep';

/// Every component, as a screen would use it. Each renders in a column of
/// the window's width; none may overflow.
final Map<String, Widget Function()> _components = {
  'AppCard': () => const AppCard(child: Text(_long)),
  'AppCard, interactive': () => const AppCard(onTap: _noop, child: Text(_long)),
  'AppCard, toned and flat': () => const Column(
    children: [
      AppCard(tone: AppTone.accent, child: Text(_long)),
      SizedBox(height: AppTokens.spaceMd),
      AppCard(raised: false, child: Text(_long)),
    ],
  ),
  'AppSectionHeader': () => const AppSectionHeader(
    eyebrow: 'Guides',
    title: _long,
    subtitle: _long,
    count: 51024,
    trailing: TextButton(onPressed: _noop, child: Text('All')),
  ),
  'AppSectionHeader, dense': () => const AppSectionHeader(
    title: _long,
    count: 1284,
    dense: true,
    trailing: IconButton(
      onPressed: _noop,
      icon: Icon(LucideIcons.chevronRight),
    ),
  ),
  'AppStatusChip, every kind': () => Wrap(
    spacing: AppTokens.spaceSm,
    runSpacing: AppTokens.spaceSm,
    children: [
      for (final kind in AppStatusKind.values) AppStatusChip(kind: kind),
      for (final kind in AppStatusKind.values)
        AppStatusChip(kind: kind, dense: true),
    ],
  ),
  'AppStatusChip, long label, tappable': () => const AppStatusChip(
    kind: AppStatusKind.conflict,
    label: 'Conflict — needs your decision, and a lot more words than fit',
    tooltip: 'Changed here and on another device.',
    onTap: _noop,
  ),
  'AppStatusPill, every connection': () => Wrap(
    spacing: AppTokens.spaceSm,
    runSpacing: AppTokens.spaceSm,
    children: [
      for (final connection in AppConnection.values)
        AppStatusPill(connection: connection, pending: 1234, onTap: _noop),
    ],
  ),
  'AppStamp, every tone': () => Wrap(
    spacing: AppTokens.spaceSm,
    runSpacing: AppTokens.spaceSm,
    children: [
      for (final tone in AppTone.values)
        AppStamp(tone.name, tone: tone, icon: LucideIcons.check),
    ],
  ),
  'AppEmptyState': () => const AppEmptyState(
    icon: LucideIcons.listTodo,
    title: _long,
    message: _long,
    action: FilledButton(onPressed: _noop, child: Text('Add todo')),
  ),
  'AppEmptyState.error': () => const AppEmptyState.error(
    title: 'Could not load the todos',
    message: _long,
    action: OutlinedButton(onPressed: _noop, child: Text('Try again')),
  ),
  'AppCodeBlock': () => const AppCodeBlock(
    code:
        'final engine = SyncEngine(db: db, transport: transport, '
        'tables: [todoSync], config: const SyncConfig(pageSize: 500));\n'
        '// a comment\nawait engine.sync();\n',
    language: 'dart',
    title: 'lib/a/very/long/path/to/the/file/that/does/not/fit/main.dart',
  ),
  'AppCodeBlock, unknown language': () =>
      const AppCodeBlock(code: 'flowchart LR\n  A --> B', language: 'mermaid'),
  'AppCallout, every tone': () => Column(
    children: [
      for (final tone in [null, ...AppTone.values]) ...[
        AppCallout(tone: tone, title: 'Important', child: const Text(_long)),
        const SizedBox(height: AppTokens.spaceSm),
      ],
    ],
  ),
  'AppSearchMark': () => const AppSearchMark(
    segments: [
      SearchSegment('Turkish letters fold both ways: '),
      SearchSegment('ışık', isMatch: true),
      SearchSegment(' finds "isik", and '),
      SearchSegment('Iğdır', isMatch: true),
      SearchSegment(' keeps its accents.'),
    ],
    maxLines: 2,
  ),
  'AppResultRow, every state': () => Column(
    children: [
      for (final state in AppResultState.values) ...[
        AppResultRow(
          id: 'S12',
          title: _long,
          state: state,
          expectation: _long,
          details: 'expected 0 pending, found 4 (todos/7f3a0c1e-…, notes/…)',
          onRun: _noop,
        ),
        const SizedBox(height: AppTokens.spaceMd),
      ],
    ],
  ),
  'AppLogo, every size': () => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AppLogo.mark(size: 16),
      AppLogo(),
      AppLogo.hero(),
      AppLogo.hero(size: 96),
    ],
  ),
  'AppListRow': () => const Column(
    children: [
      AppListRow(
        leading: Checkbox(value: true, onChanged: _onChecked),
        title: Text(_long),
        subtitle: Text(_long),
        meta: Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceXs,
          children: [
            AppStatusChip(
              kind: AppStatusKind.retrying,
              onTap: _noop,
              label: 'Waiting to retry',
            ),
            AppStamp('Due today', tone: AppTone.caution),
          ],
        ),
        trailing: IconButton(onPressed: _noop, icon: Icon(LucideIcons.trash2)),
        onTap: _noop,
      ),
      AppListRow(selected: true, title: Text(_long), dense: true),
      AppListRow(enabled: false, title: Text(_long)),
    ],
  ),
  'AppChoiceCard, side by side': () => const Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: AppChoiceCard(
          label: 'Local',
          icon: LucideIcons.smartphone,
          value: _long,
          selected: true,
          onTap: _noop,
        ),
      ),
      SizedBox(width: AppTokens.spaceSm),
      Expanded(
        child: AppChoiceCard(
          label: 'A very long label for the server side',
          value: _long,
          selected: false,
          onTap: null,
        ),
      ),
    ],
  ),
  'AppToastCard, every kind': () => Column(
    children: [
      for (final kind in AppToastKind.values)
        Padding(
          padding: const EdgeInsets.only(bottom: AppTokens.spaceMd),
          child: Builder(
            builder: (context) => AppToastCard(
              kind: kind,
              message: _long,
              detail: _long,
              height: AppToastCard.heightFor(
                context,
                message: _long,
                detail: _long,
              ),
              onClose: _noop,
            ),
          ),
        ),
    ],
  ),
  'AppSyncDiagram, both scenes': () => const Column(
    children: [
      AppSyncDiagram(),
      SizedBox(height: AppTokens.spaceMd),
      AppSyncDiagram(scene: AppSyncScene.multi),
    ],
  ),
  'AppSheetLayout': () => const SizedBox(
    height: 420,
    child: AppSheetSurface(
      child: AppSheetLayout(
        title: _long,
        subtitle: _long,
        body: Text('$_long $_long $_long $_long $_long $_long'),
        actions: [
          TextButton(onPressed: _noop, child: Text('Cancel')),
          FilledButton(onPressed: _noop, child: Text('Save changes')),
        ],
      ),
    ),
  ),
  'AppDocsLayout': () => const SizedBox(
    height: 480,
    child: AppDocsLayout(
      sidebar: SingleChildScrollView(child: Text(_long)),
      toc: SingleChildScrollView(child: Text(_long)),
      content: SingleChildScrollView(child: Text('$_long $_long')),
    ),
  ),
  'Material buttons': () => Wrap(
    spacing: AppTokens.spaceSm,
    runSpacing: AppTokens.spaceSm,
    children: [
      const FilledButton(onPressed: _noop, child: Text('Send now')),
      FilledButton.icon(
        onPressed: _noop,
        icon: const Icon(LucideIcons.refreshCw),
        label: const Text('Sync now'),
      ),
      const OutlinedButton(onPressed: _noop, child: Text('Get changes')),
      const OutlinedButton(onPressed: null, child: Text('Disabled')),
      const TextButton(onPressed: _noop, child: Text('Cancel')),
      Builder(
        builder: (context) => FilledButton(
          onPressed: _noop,
          style: AppButtonStyles.danger(context),
          child: const Text('Delete anyway'),
        ),
      ),
      const IconButton.filled(
        onPressed: _noop,
        icon: Icon(LucideIcons.flaskConical),
      ),
      const FloatingActionButton.extended(
        heroTag: null,
        onPressed: _noop,
        icon: Icon(LucideIcons.plus),
        label: Text('Add todo'),
      ),
    ],
  ),
  'Material inputs and chips': () => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const TextField(
        decoration: InputDecoration(
          labelText: 'Title',
          errorText: 'A title is required.',
        ),
      ),
      const SizedBox(height: AppTokens.spaceMd),
      Wrap(
        spacing: AppTokens.spaceSm,
        runSpacing: AppTokens.spaceSm,
        children: [
          ChoiceChip(
            label: const Text('Todos'),
            selected: true,
            onSelected: (_) {},
          ),
          FilterChip(
            label: const Text('#destek'),
            selected: false,
            onSelected: (_) {},
          ),
          Switch(value: true, onChanged: (_) {}),
          Checkbox(value: true, onChanged: (_) {}),
        ],
      ),
    ],
  ),
};

void main() {
  // QA 2026-09-28 #13: a snippet of a page's source keeps its line breaks,
  // and two lines of it could stop before the matched word.
  testWidgets('a snippet flows as one paragraph: in two lines, the matched '
      'word is on screen', (tester) async {
    const segments = [
      SearchSegment('…out underscore\n\n2. "Sync'),
      SearchSegment('Outbox', isMatch: true),
      SearchSegment(' table not found" / "SyncCursors table not f…'),
    ];
    await pumpDesign(
      tester,
      const SizedBox(
        width: 520,
        child: AppSearchMark(segments: segments, maxLines: 2),
      ),
      size: desktop,
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(AppSearchMark),
        matching: find.byType(RichText),
      ),
    );
    final text = paragraph.text.toPlainText();
    expect(text, isNot(contains('\n')));
    expect(text, startsWith('…out underscore 2. "SyncOutbox table'));
    final match = text.indexOf('Outbox');
    final at = paragraph.getOffsetForCaret(
      TextPosition(offset: match),
      Rect.zero,
    );
    expect(at.dy, lessThan(paragraph.size.height));

    expect(
      AppSearchMark.flowing(const [
        SearchSegment('a \n'),
        SearchSegment('\t b', isMatch: true),
        SearchSegment('  '),
        SearchSegment('c'),
      ]),
      const [
        SearchSegment('a '),
        SearchSegment('b', isMatch: true),
        SearchSegment(' '),
        SearchSegment('c'),
      ],
    );
  });

  test('a count is said with its noun, in the singular for one', () {
    expect(counted(1, 'document'), '1 document');
    expect(counted(0, 'document'), '0 documents');
    expect(counted(1234, 'document'), '1,234 documents');
    expect(counted(2, 'match', many: 'matches'), '2 matches');
    expect(counted(1, 'match', many: 'matches'), '1 match');
    // The noun alone, for a count written some other way.
    expect(nounOf(1, 'row'), 'row');
    expect(nounOf(1000, 'row'), 'rows');
    expect(nounOf(2, 'body', many: 'bodies'), 'bodies');
  });

  for (final brightness in Brightness.values) {
    for (final size in [narrowPhone, desktop]) {
      group('${brightness.name}, ${size.width.toInt()} wide:', () {
        for (final entry in _components.entries) {
          testWidgets('${entry.key} renders without overflow', (tester) async {
            await pumpDesign(
              tester,
              entry.value(),
              brightness: brightness,
              size: size,
              scroll: true,
            );
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          });
        }
      });
    }
  }

  group('large text (1.5×), 320 wide:', () {
    for (final entry in _components.entries) {
      testWidgets('${entry.key} renders without overflow', (tester) async {
        await pumpDesign(
          tester,
          entry.value(),
          size: narrowPhone,
          textScale: 1.5,
          scroll: true,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('motion:', () {
    testWidgets('the hero diagram moves, and stands still with reduced '
        'motion', (tester) async {
      await pumpDesign(
        tester,
        const AppSyncDiagram(key: ValueKey('moving')),
        reducedMotion: false,
        scroll: true,
      );
      // It never settles while it moves.
      var settled = true;
      try {
        await tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 2),
        );
      } on FlutterError {
        settled = false;
      }
      expect(settled, isFalse);
      expect(tester.takeException(), isNull);

      await pumpDesign(
        tester,
        const AppSyncDiagram(key: ValueKey('still')),
        scroll: true,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    // QA 2026-09-28 F12: in the dark theme an armed experiment card was
    // near-white text on yellow — its texts name the theme's styles, which
    // carry the dark page's ink.
    testWidgets("a sticker card prints what it holds in the sticker's print "
        'in the dark theme too — text that names a theme style included', (
      tester,
    ) async {
      await pumpDesign(
        tester,
        AppCard(
          tone: AppTone.accent,
          child: Builder(
            builder: (context) => Column(
              children: [
                Text('Title', style: Theme.of(context).textTheme.titleMedium),
                Text(
                  'Must not happen',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.of(context).text(AppTone.negative),
                  ),
                ),
              ],
            ),
          ),
        ),
        brightness: Brightness.dark,
        scroll: true,
      );
      final fill = AppColors.dark.fill(AppTone.accent);
      for (final text in ['Title', 'Must not happen']) {
        final color = tester
            .widget<RichText>(
              find.descendant(
                of: find.text(text),
                matching: find.byType(RichText),
              ),
            )
            .text
            .style!
            .color!;
        expect(
          contrastRatio(color, fill),
          greaterThanOrEqualTo(4.5),
          reason: '$text: ${contrastRatio(color, fill).toStringAsFixed(2)}:1',
        );
      }
    });

    testWidgets('a pressed card sinks onto its shadow', (tester) async {
      await pumpDesign(
        tester,
        const AppCard(onTap: _noop, child: Text('Press me')),
        scroll: true,
      );
      final before = tester.getTopLeft(find.text('Press me'));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Press me')),
      );
      await tester.pumpAndSettle();
      final pressed = tester.getTopLeft(find.text('Press me'));
      expect(
        pressed - before,
        const Offset(AppTokens.shadowMd, AppTokens.shadowMd),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Press me')), before);
    });

    testWidgets('a tappable status chip is 44 tall to hit', (tester) async {
      await pumpDesign(
        tester,
        const Align(
          alignment: Alignment.topLeft,
          child: AppStatusChip(kind: AppStatusKind.synced, onTap: _noop),
        ),
        scroll: true,
      );
      expect(
        tester.getSize(find.byType(AppStatusChip)).height,
        greaterThanOrEqualTo(AppTokens.minTarget),
      );
    });

    // QA round 6, N39: the chip's node, `excludeSemantics` over its ink
    // well, had its words and its tap and none of its focus — a Tab stop of
    // Flutter's that no element of the page stood for.
    testWidgets('a tappable status chip is one node the browser\'s focus can '
        'be on: a button with its words, its sentence, its tap and its '
        'focus; one that does nothing is its words', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppStatusChip(
              kind: AppStatusKind.synced,
              tooltip: 'The same version here and on the server.',
              onTap: _noop,
            ),
            AppStatusChip(kind: AppStatusKind.queued, label: 'Only here'),
          ],
        ),
        scroll: true,
      );
      final tappable = find.byType(AppStatusChip).first;
      expect(
        tester.getSemantics(tappable),
        matchesSemantics(
          label: 'Synced',
          tooltip: 'The same version here and on the server.',
          isButton: true,
          hasTapAction: true,
          hasFocusAction: true,
          isFocusable: true,
        ),
      );
      Focus.of(tester.element(find.text('Synced'))).requestFocus();
      await tester.pump();
      expect(
        tester.getSemantics(tappable),
        isSemantics(label: 'Synced', isFocused: true),
      );
      expect(
        tester.getSemantics(find.byType(AppStatusChip).last),
        matchesSemantics(label: 'Only here'),
      );
      semantics.dispose();
    });

    testWidgets('a result row says its verdict to a screen reader', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        const AppResultRow(
          id: 'S3',
          title: 'Two devices',
          state: AppResultState.pass,
        ),
        scroll: true,
      );
      expect(find.bySemanticsLabel('S3 result: PASS'), findsOneWidget);
      semantics.dispose();
    });
  });
}
