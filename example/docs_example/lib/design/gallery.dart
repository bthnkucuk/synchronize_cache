import 'dart:async';
import 'dart:math' as math;

import 'package:docs_example/design/design.dart';
import 'package:docs_example/design/markdown.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:search_engine/search_engine.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// Every token and component of the design system, in the current theme,
/// with a light/dark switch. The app routes it at `/design`.
///
/// Sheets and dialogs are routes, so the gallery does not open them itself:
/// it asks, through [onOpenSheet], [onOpenPicker] and [onOpenDialog], and
/// the app pushes its routes over `/design`. Without them the buttons are
/// off. Toasts, sheets and dialogs show in the app's theme; everything else
/// follows the switch.
class DesignGallery extends StatefulWidget {
  const new({
    super.key,
    this.onOpenSheet,
    this.onOpenPicker,
    this.onOpenDialog,
  });

  /// Opens a sheet route — a form over the gallery.
  final VoidCallback? onOpenSheet;

  /// Opens a picker sheet route, which pops what was picked.
  final VoidCallback? onOpenPicker;

  /// Opens a dialog route, which pops the decision.
  final VoidCallback? onOpenDialog;

  @override
  State<DesignGallery> createState() => _DesignGalleryState();
}

class _DesignGalleryState extends State<DesignGallery> {
  bool? _dark;

  @override
  Widget build(BuildContext context) {
    final dark = _dark ?? Theme.of(context).brightness == Brightness.dark;
    return Theme(
      data: dark ? AppTheme.dark() : AppTheme.light(),
      child: Builder(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: _Header(
                    dark: dark,
                    onDark: (value) => setState(() => _dark = value),
                  ),
                ),
                SuperSliverList.list(
                  children: [
                    const _Section(
                      'Palette',
                      'Ink on paper, and stickers',
                      _Palette(),
                    ),
                    const _Section(
                      'Type',
                      'Space Grotesk, Inter, JetBrains Mono',
                      _Type(),
                    ),
                    const _Section(
                      'Space, radii, lines, shadows',
                      null,
                      _Measures(),
                    ),
                    const _Section(
                      'Buttons',
                      'Three weights and a danger',
                      _Buttons(),
                    ),
                    const _Section('Inputs and controls', null, _Inputs()),
                    const _Section(
                      'Chips, sync states, stamps',
                      null,
                      _Chips(),
                    ),
                    const _Section('Cards', null, _Cards()),
                    const _Section(
                      'Lists',
                      'Rows on the page, rules between',
                      _Lists(),
                    ),
                    const _Section(
                      'Tables',
                      'AppTableSection, AppTableRow, AppTableNote',
                      _Tables(),
                    ),
                    const _Section('Callouts and choices', null, _Callouts()),
                    const _Section(
                      'Pager',
                      'One page at a time: the arrows, a swipe, ← and →',
                      _Pager(),
                    ),
                    const _Section(
                      'Scenario results',
                      'PASS / FAIL / running',
                      _Results(),
                    ),
                    const _Section(
                      'Empty and error states',
                      null,
                      _EmptyStates(),
                    ),
                    const _Section(
                      'Transient states',
                      'What is on its way: after 200 ms, for 400 ms at least',
                      _Transients(),
                    ),
                    const _Section('Code', null, _Code()),
                    const _Section(
                      'Docs page',
                      'AppMarkdownStyle',
                      _Markdown(),
                    ),
                    _Section(
                      'Toasts, sheets, dialogs',
                      null,
                      _Overlays(
                        onOpenSheet: widget.onOpenSheet,
                        onOpenPicker: widget.onOpenPicker,
                        onOpenDialog: widget.onOpenDialog,
                      ),
                    ),
                    const _Section(
                      'Window',
                      'AppWindow: the demo as an app of its own',
                      _Window(),
                    ),
                    const _Section(
                      'Windows side by side',
                      'AppWindowRow, AppWindowSwitcher: a device each',
                      _WindowRow(),
                    ),
                    const _Section(
                      'Menus',
                      'AppMenu: next to what it is for — a sheet on a phone',
                      _Menus(),
                    ),
                    const _Section(
                      'Tabs',
                      'AppTabStrip: pinned, closable, unsaved, overflowing',
                      _Tabs(),
                    ),
                    const _Section(
                      'Sidebar and bottom bar',
                      'AppSidebar open and as a rail, AppWindowBottomBar',
                      _Navigation(),
                    ),
                    const _Section(
                      'Search palette',
                      'A route over every page',
                      _SearchPaletteDemo(),
                    ),
                    const _Section('Hero', 'AppSyncDiagram', _Hero()),
                  ],
                ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: AppTokens.space2xl),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const new({required this.dark, required this.onDark});

  final bool dark;
  final ValueChanged<bool> onDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Padding(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceLg,
        AppTokens.spaceMd,
        AppTokens.spaceMd,
      ),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          const AppLogo.hero(size: 40),
          const SizedBox(height: AppTokens.spaceLg),
          Text(
            'HARD COPY',
            style: AppTypography.of(context).eyebrow
                .copyWith(color: colors.inkMuted),
          ),
          const SizedBox(height: AppTokens.spaceXs),
          Text('The design system', style: theme.textTheme.displaySmall),
          const SizedBox(height: AppTokens.spaceSm),
          Text(
            'Ink on paper, flat sticker colors, and a solid offset shadow '
            'under everything that can be picked up.',
            style: AppTypography.of(context).lead.copyWith(color: colors.ink),
          ),
          const SizedBox(height: AppTokens.spaceMd),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: false,
                label: Text('Light'),
                icon: Icon(LucideIcons.sun),
              ),
              ButtonSegment(
                value: true,
                label: Text('Dark'),
                icon: Icon(LucideIcons.moon),
              ),
            ],
            selected: {dark},
            onSelectionChanged: (value) => onDark(value.first),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const new(this.title, this.subtitle, this.child);

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceXl,
        AppTokens.spaceMd,
        0,
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          AppSectionHeader(title: title, subtitle: subtitle),
          const SizedBox(height: AppTokens.spaceMd),
          child,
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const new(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .only(top: AppTokens.spaceMd, bottom: AppTokens.spaceSm),
    child: Text(
      text.toUpperCase(),
      style: AppTypography.of(context).eyebrow
          .copyWith(color: AppColors.of(context).inkMuted),
    ),
  );
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

class _Palette extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final page = [
      ('paper', c.paper, null),
      ('sheet', c.sheet, null),
      ('wash', c.wash, null),
      ('ink', c.ink, contrastRatio(c.ink, c.paper)),
      ('inkMuted', c.inkMuted, contrastRatio(c.inkMuted, c.paper)),
      ('rule', c.rule, null),
      ('shadow', c.shadow, contrastRatio(c.shadow, c.paper)),
      ('link', c.link, contrastRatio(c.link, c.paper)),
      ('focus', c.focus, contrastRatio(c.focus, c.paper)),
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const _Label('Page — ratio against paper'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            for (final (name, color, ratio) in page)
              _Swatch(name: name, color: color, ratio: ratio),
          ],
        ),
        const _Label('Tones — sticker fill with sticker ink, text on paper'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            for (final tone in AppTone.values) _ToneSwatch(tone: tone),
          ],
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const new({required this.name, required this.color, this.ratio});

  final String name;
  final Color color;
  final double? ratio;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final typo = AppTypography.of(context);
    return SizedBox(
      width: 150,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: c.ink, width: AppTokens.borderWidth),
              borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
            ),
          ),
          const SizedBox(width: AppTokens.spaceSm),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(name, style: Theme.of(context).textTheme.labelMedium),
                Text(
                  ratio == null
                      ? _hex(color)
                      : '${_hex(color)} ${ratio!.toStringAsFixed(1)}:1',
                  style: typo.data.copyWith(color: c.inkMuted, fontSize: 11),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ToneSwatch extends StatelessWidget {
  const new({required this.tone});

  final AppTone tone;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final typo = AppTypography.of(context);
    final onFill = contrastRatio(c.stickerInk, c.fill(tone));
    final onPaper = contrastRatio(c.text(tone), c.paper);
    return SizedBox(
      width: 150,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          AppStamp(tone.name, tone: tone),
          const SizedBox(height: AppTokens.spaceXs),
          Text(
            '${tone.name} text',
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: c.text(tone)),
          ),
          Text(
            '${onFill.toStringAsFixed(1)}:1 · ${onPaper.toStringAsFixed(1)}:1',
            style: typo.data.copyWith(color: c.inkMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _Type extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final typo = AppTypography.of(context);
    final c = AppColors.of(context);
    final roles = <(String, TextStyle?)>[
      ('displayLarge', t.displayLarge),
      ('displayMedium', t.displayMedium),
      ('displaySmall', t.displaySmall),
      ('headlineLarge', t.headlineLarge),
      ('headlineMedium', t.headlineMedium),
      ('headlineSmall', t.headlineSmall),
      ('titleLarge', t.titleLarge),
      ('titleMedium', t.titleMedium),
      ('titleSmall', t.titleSmall),
      ('bodyLarge', t.bodyLarge),
      ('bodyMedium', t.bodyMedium),
      ('bodySmall', t.bodySmall),
      ('labelLarge', t.labelLarge),
      ('labelMedium', t.labelMedium),
      ('labelSmall', t.labelSmall),
      ('prose', typo.prose.copyWith(color: c.ink)),
      ('lead', typo.lead.copyWith(color: c.ink)),
      ('code', typo.code.copyWith(color: c.ink)),
      ('data', typo.data.copyWith(color: c.ink)),
      ('stamp', typo.stamp.copyWith(color: c.ink)),
      ('eyebrow', typo.eyebrow.copyWith(color: c.ink)),
      ('chip', typo.chip.copyWith(color: c.ink)),
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        for (final (name, style) in roles)
          Padding(
            padding: const .only(bottom: AppTokens.spaceSm),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(
                  '$name · ${style?.fontFamily} ${style?.fontSize} '
                  '${style?.fontWeight?.value}',
                  style: typo.data.copyWith(color: c.inkMuted, fontSize: 11),
                ),
                Text(
                  name == 'stamp' || name == 'eyebrow'
                      ? 'READ LOCALLY. SYNC WHEN READY.'
                      : 'Read locally. Sync when ready.',
                  style: style,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Measures extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final typo = AppTypography.of(context);
    final spaces = [
      ('2xs', AppTokens.space2xs),
      ('xs', AppTokens.spaceXs),
      ('sm', AppTokens.spaceSm),
      ('smPlus', AppTokens.spaceSmPlus),
      ('md', AppTokens.spaceMd),
      ('lg', AppTokens.spaceLg),
      ('xl', AppTokens.spaceXl),
      ('2xl', AppTokens.space2xl),
      ('3xl', AppTokens.space3xl),
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const _Label('Spacing'),
        for (final (name, value) in spaces)
          Padding(
            padding: const .only(bottom: AppTokens.spaceXs),
            child: Row(
              children: [
                SizedBox(
                  width: 72,
                  child: Text(
                    '$name ${value.toInt()}',
                    style: typo.data.copyWith(color: c.inkMuted),
                  ),
                ),
                Container(width: value, height: 12, color: c.ink),
              ],
            ),
          ),
        const _Label('Radii and hard shadows'),
        Wrap(
          spacing: AppTokens.spaceLg,
          runSpacing: AppTokens.spaceLg,
          children: [
            for (final (name, radius, depth) in const [
              ('sm · 2', AppTokens.radiusSm, AppTokens.shadowSm),
              ('md · 4', AppTokens.radiusMd, AppTokens.shadowMd),
              ('lg · 6', AppTokens.radiusLg, AppTokens.shadowLg),
            ])
              Container(
                width: 96,
                height: 64,
                alignment: .center,
                decoration: AppDecorations.raised(
                  c,
                  radius: radius,
                  depth: depth,
                ),
                child: Text(name, style: typo.data),
              ),
          ],
        ),
        const _Label('Breakpoints'),
        Text(
          'compact < ${AppTokens.compactBreakpoint.toInt()} ≤ medium < '
          '${AppTokens.expandedBreakpoint.toInt()} ≤ expanded; docs TOC from '
          '${AppTokens.wideBreakpoint.toInt()}. Content ≤ '
          '${AppTokens.contentMaxWidth.toInt()}, prose ≤ '
          '${AppTokens.readingMaxWidth.toInt()}. Now: '
          '${AppWindowSize.of(context).name}.',
          style: typo.data.copyWith(color: c.ink),
        ),
      ],
    );
  }
}

class _Buttons extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    void noop() {}
    return Column(
      crossAxisAlignment: .start,
      children: [
        Wrap(
          spacing: AppTokens.spaceSmPlus,
          runSpacing: AppTokens.spaceSmPlus,
          children: [
            FilledButton(onPressed: noop, child: const Text('Send now')),
            FilledButton.icon(
              onPressed: noop,
              icon: const Icon(LucideIcons.refreshCw),
              label: const Text('Sync now'),
            ),
            OutlinedButton(onPressed: noop, child: const Text('Get changes')),
            OutlinedButton.icon(
              onPressed: noop,
              icon: const Icon(LucideIcons.download),
              label: const Text('Full resync'),
            ),
            TextButton(onPressed: noop, child: const Text('Cancel')),
            FilledButton(
              onPressed: noop,
              style: AppButtonStyles.danger(context),
              child: const Text('Delete anyway'),
            ),
          ],
        ),
        const _Label('Disabled'),
        const Wrap(
          spacing: AppTokens.spaceSmPlus,
          runSpacing: AppTokens.spaceSmPlus,
          children: [
            FilledButton(onPressed: null, child: Text('Send now')),
            OutlinedButton(onPressed: null, child: Text('Get changes')),
            TextButton(onPressed: null, child: Text('Cancel')),
          ],
        ),
        const _Label('Icon buttons and the floating action'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: .center,
          children: [
            AppIconButton(
              onPressed: noop,
              tooltip: 'Delete',
              icon: const Icon(LucideIcons.trash2),
            ),
            AppIconButton.filled(
              onPressed: noop,
              tooltip: 'Search lab',
              icon: const Icon(LucideIcons.flaskConical),
            ),
            AppIconButton.filledTonal(
              onPressed: noop,
              tooltip: 'Sync',
              icon: const Icon(LucideIcons.refreshCw),
            ),
            AppIconButton.outlined(
              onPressed: noop,
              tooltip: 'History',
              icon: const Icon(LucideIcons.history),
            ),
            FloatingActionButton.extended(
              heroTag: null,
              onPressed: noop,
              icon: const Icon(LucideIcons.plus),
              label: const Text('Add todo'),
            ),
          ],
        ),
      ],
    );
  }
}

class _Inputs extends StatefulWidget {
  const new();

  @override
  State<_Inputs> createState() => _InputsState();
}

class _InputsState extends State<_Inputs> {
  bool _check = true;
  bool _switch = true;
  int _radio = 1;
  double _slider = 0.4;
  String _sort = 'relevance';

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const TextField(
          autofillHints: null,
          decoration: InputDecoration(
            labelText: 'Title',
            hintText: 'What needs doing?',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const TextField(
          autofillHints: null,
          decoration: InputDecoration(
            labelText: 'Another name',
            errorText: 'A user name is 1 to 32 letters, digits or _.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const TextField(
          autofillHints: null,
          enabled: false,
          decoration: InputDecoration(
            labelText: 'Disabled',
            helperText: 'Nothing to change here.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const TextField(
          autofillHints: null,
          decoration: InputDecoration(
            hintText: 'Search the docs',
            prefixIcon: Icon(LucideIcons.search),
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: .center,
          children: [
            // Every control has a name, as a screen's would (QA round 6's
            // tree check: a Tab stop the reader hears nothing of).
            Checkbox(
              value: _check,
              semanticLabel: 'Done',
              onChanged: (value) => setState(() => _check = value ?? false),
            ),
            MergeSemantics(
              child: Semantics(
                label: 'Live updates',
                child: Switch(
                  value: _switch,
                  onChanged: (value) => setState(() => _switch = value),
                ),
              ),
            ),
            RadioGroup<int>(
              groupValue: _radio,
              onChanged: (value) => setState(() => _radio = value ?? 0),
              child: Row(
                mainAxisSize: .min,
                children: [
                  MergeSemantics(
                    child: Semantics(
                      label: 'Option A',
                      child: const Radio<int>(value: 0),
                    ),
                  ),
                  MergeSemantics(
                    child: Semantics(
                      label: 'Option B',
                      child: const Radio<int>(value: 1),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        MergeSemantics(
          child: Semantics(
            label: 'Volume',
            child: Slider(
              value: _slider,
              onChanged: (value) => setState(() => _slider = value),
            ),
          ),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'relevance', label: Text('Best match')),
            ButtonSegment(value: 'recency', label: Text('Newest')),
          ],
          selected: {_sort},
          onSelectionChanged: (value) => setState(() => _sort = value.first),
        ),
        const _Label('Progress'),
        const LinearProgressIndicator(value: 0.62),
        const SizedBox(height: AppTokens.spaceMd),
        const Align(
          alignment: .centerLeft,
          child: CircularProgressIndicator(value: 0.62),
        ),
      ],
    );
  }
}

class _Chips extends StatefulWidget {
  const new();

  @override
  State<_Chips> createState() => _ChipsState();
}

class _ChipsState extends State<_Chips> {
  final Set<String> _channels = {'destek'};
  String _kind = 'everything';

  @override
  Widget build(BuildContext context) {
    void noop() {}
    return Column(
      crossAxisAlignment: .start,
      children: [
        const _Label('Choice and filter chips'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            for (final (kind, icon) in const [
              ('everything', LucideIcons.layers),
              ('todos', LucideIcons.squareCheck),
              ('notes', LucideIcons.stickyNote),
            ])
              ChoiceChip(
                avatar: Icon(icon),
                label: Text(kind),
                selected: _kind == kind,
                onSelected: (_) => setState(() => _kind = kind),
              ),
            for (final channel in const ['genel', 'destek', 'sunucu'])
              FilterChip(
                label: Text('#$channel'),
                selected: _channels.contains(channel),
                onSelected: (picked) => setState(
                  () => picked
                      ? _channels.add(channel)
                      : _channels.remove(channel),
                ),
              ),
          ],
        ),
        const _Label('Sync-state chips'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            for (final kind in AppStatusKind.values) AppStatusChip(kind: kind),
          ],
        ),
        const SizedBox(height: AppTokens.spaceSm),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            AppStatusChip(
              kind: AppStatusKind.queued,
              label: 'Only on this device',
              tooltip: 'Created here; the server has never seen it.',
              onTap: noop,
            ),
            AppStatusChip(
              kind: AppStatusKind.conflict,
              label: 'Conflict — needs your decision',
              onTap: noop,
            ),
            const AppStatusChip(kind: AppStatusKind.synced, dense: true),
          ],
        ),
        const _Label('Status pill'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            AppStatusPill(connection: AppConnection.online, onTap: noop),
            AppStatusPill(
              connection: AppConnection.syncing,
              pending: 3,
              onTap: noop,
            ),
            const AppStatusPill(connection: AppConnection.offline, pending: 12),
            const AppStatusPill(connection: AppConnection.decision, pending: 1),
            const AppStatusPill(connection: AppConnection.error, pending: 1),
          ],
        ),
        const _Label('Count stickers'),
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: .center,
          children: [
            const AppCountSticker(count: 3),
            const AppCountSticker(count: 42, tone: AppTone.info),
            const AppCountSticker(count: 1204, tone: AppTone.conflict),
            AppIconButton(
              tooltip: 'Filters — 2 on',
              onPressed: noop,
              icon: const AppIconBadge(
                count: 2,
                child: Icon(LucideIcons.listFilter),
              ),
            ),
          ],
        ),
        const _Label('Stamps'),
        const Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            AppStamp('Pass', tone: AppTone.positive, icon: LucideIcons.check),
            AppStamp('Fail', tone: AppTone.negative, icon: LucideIcons.x),
            AppStamp('Armed', tone: AppTone.accent),
            AppStamp('Changed', tone: AppTone.caution),
            AppStamp('Dart', tone: AppTone.accent),
            AppLoadingStamp('Loading the demo'),
          ],
        ),
      ],
    );
  }
}

class _Cards extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        AppCard(
          onTap: () {},
          child: Column(
            crossAxisAlignment: .start,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.send),
                  const SizedBox(width: AppTokens.spaceSm),
                  Expanded(
                    child: Text(
                      'Outbox pattern',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.spaceXs),
              const Text(
                'Write locally, queue in the outbox, push when online. '
                'Press me: I sink onto my shadow.',
              ),
            ],
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        AppCard(
          tone: AppTone.accent,
          // Styles read inside the sticker: its print, in both themes.
          child: Builder(
            builder: (context) => Column(
              crossAxisAlignment: .start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '1 · No connection',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const AppStamp('Armed', tone: AppTone.negative),
                  ],
                ),
                const SizedBox(height: AppTokens.spaceXs),
                Text(
                  'What must not happen: a change lost.',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.of(context).text(AppTone.negative),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const AppCard(
          raised: false,
          child: Text('A flat card: the outline without the shadow.'),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const Card(
          child: Padding(
            padding: .all(AppTokens.spaceMd),
            child: Text('Material Card, through the theme.'),
          ),
        ),
      ],
    );
  }
}

List<SearchSegment> _segments(String text, String match) {
  final at = text.toLowerCase().indexOf(match.toLowerCase());
  if (at < 0) return [SearchSegment(text)];
  return [
    SearchSegment(text.substring(0, at)),
    SearchSegment(text.substring(at, at + match.length), isMatch: true),
    SearchSegment(text.substring(at + match.length)),
  ];
}

/// A table of a database, row by row — the demo's Tables page: a head
/// with the table's badges and features, rows with their chips and device
/// stamps, what the server holds (a peek) and what the last sync did; a
/// child row under its parent, a tombstone, and a table with no rows.
class _Tables extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    void noop() {}
    Widget button(String label, IconData icon) => OutlinedButton.icon(
      style: AppButtonStyles.compact(context),
      onPressed: noop,
      icon: Icon(icon),
      label: Text(label),
    );
    final ask = TextButton.icon(
      style: AppButtonStyles.compact(context),
      onPressed: noop,
      icon: const Icon(LucideIcons.serverCog),
      label: const Text('Ask the server'),
    );
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        AppTableSection(
          name: 'tags',
          count: 3,
          badges: const [
            AppStamp(
              'serverWins',
              tone: AppTone.conflict,
              icon: LucideIcons.gitMerge,
            ),
          ],
          sentence:
              'The server keeps its version: a rename made here loses to one '
              'made elsewhere.',
          actions: [button('Set up the tables', LucideIcons.wandSparkles)],
          rows: [
            AppTableRow(
              title: 'home',
              status: const AppStatusChip(
                kind: AppStatusKind.synced,
                label: 'Synced',
                dense: true,
              ),
              meta: const [
                Text('updated 14:02:07'),
                AppStamp('this device', icon: LucideIcons.smartphone),
              ],
              actions: [button('Rename here', LucideIcons.pencil), ask],
            ),
            AppTableRow(
              title: 'office',
              status: const AppStatusChip(
                kind: AppStatusKind.queued,
                label: 'Changes not sent yet',
                dense: true,
              ),
              meta: const [
                Text('updated 14:03:10'),
                AppStamp('this device', icon: LucideIcons.smartphone),
              ],
              notes: const [
                AppTableNote(
                  label: 'The server, at 14:03:12',
                  tone: AppTone.caution,
                  child: Text(
                    '“team” · updated 14:03:01 · LAB\n'
                    'Not what this device has: name.',
                  ),
                ),
              ],
              actions: [button('Rename here', LucideIcons.pencil), ask],
            ),
            AppTableRow(
              title: 'team',
              status: const AppStatusChip(
                kind: AppStatusKind.synced,
                label: 'Synced',
                dense: true,
              ),
              meta: const [
                Text('updated 14:03:01'),
                AppStamp(
                  'LAB',
                  icon: LucideIcons.smartphone,
                  tone: AppTone.info,
                ),
              ],
              notes: [
                AppTableNote(
                  label: 'Send now · 14:03:20',
                  tone: AppTone.conflict,
                  action: TextButton.icon(
                    style: AppButtonStyles.compact(context),
                    onPressed: noop,
                    icon: const Icon(LucideIcons.history),
                    label: const Text('See the run'),
                  ),
                  child: const Text(
                    "Conflict — the Lab's other device's version kept\n"
                    "name: the server's “team” kept; yours “office” dropped",
                  ),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceLg),
        const AppTableSection(
          name: 'checklists',
          count: 1,
          badges: [
            AppStamp('foreign key', tone: AppTone.accent),
            AppStamp('tombstones', tone: AppTone.accent),
          ],
          features: [
            (
              'Children kept · R1',
              'A pulled update of a parent is an upsert: its items stay.',
            ),
            (
              'A delete that cascades · R3',
              "A checklist's delete tombstones its items on the server.",
            ),
          ],
          rows: [
            AppTableRow(
              title: 'Packing',
              deleted: true,
              leading: Icon(LucideIcons.listChecks, size: AppTokens.iconSm),
              status: AppStatusChip(
                kind: AppStatusKind.synced,
                label: 'Synced',
                dense: true,
              ),
              meta: [Text('updated 14:05:40'), AppStamp('Tombstone')],
            ),
            AppTableRow(
              title: 'Passport',
              depth: 1,
              deleted: true,
              leading: Icon(LucideIcons.square, size: AppTokens.iconSm),
              status: AppStatusChip(
                kind: AppStatusKind.synced,
                label: 'Synced',
                dense: true,
              ),
              meta: [Text('updated 14:05:40')],
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceLg),
        const AppTableSection(
          name: 'readings',
          count: 0,
          badges: [AppStamp('batch push', tone: AppTone.accent)],
          rows: [],
          empty: 'No readings on this device yet: add twenty.',
        ),
      ],
    );
  }
}

class _Lists extends StatefulWidget {
  const new();

  @override
  State<_Lists> createState() => _ListsState();
}

class _ListsState extends State<_Lists> {
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final typo = AppTypography.of(context);
    void noop() {}
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const AppSectionHeader(title: 'Todos', count: 1284, dense: true),
        AppListRow(
          leading: Checkbox(
            value: _done,
            semanticLabel: _done
                ? 'Mark “Buy oat milk” not done'
                : 'Mark “Buy oat milk” done',
            onChanged: (value) => setState(() => _done = value ?? false),
          ),
          title: Text(
            'Buy oat milk before the shop closes',
            style: _done
                ? TextStyle(decoration: .lineThrough, color: c.inkMuted)
                : null,
          ),
          subtitle: const Text('Two cartons, the barista kind.'),
          meta: Wrap(
            spacing: AppTokens.spaceSm,
            runSpacing: AppTokens.spaceXs,
            children: [
              AppStatusChip(
                kind: AppStatusKind.queued,
                label: 'Changes not sent yet',
                onTap: noop,
              ),
              const AppStamp('Due today', tone: AppTone.caution),
            ],
          ),
          trailing: AppIconButton(
            onPressed: noop,
            tooltip: 'Delete',
            icon: const Icon(LucideIcons.trash2),
          ),
          onTap: noop,
        ),
        AppListRow(
          selected: true,
          leading: const Icon(LucideIcons.stickyNote),
          title: AppSearchMark(
            segments: _segments('Işık ve ılık süt: kahve notları', 'ışık'),
          ),
          subtitle: AppSearchMark(
            segments: _segments(
              '… sabah ışığında demlenen kahve daha tatlı …',
              'ışığ',
            ),
          ),
          trailing: const AppStamp('#notlar'),
          onTap: noop,
        ),
        AppListRow(
          leading: Icon(LucideIcons.triangleAlert, color: c.cautionText),
          title: const Text('Push failed: server error (503)'),
          subtitle: Text(
            '12:04:31 · 3 operations kept in the outbox',
            style: typo.data.copyWith(color: c.inkMuted),
          ),
          dense: true,
        ),
        const AppListRow(
          enabled: false,
          leading: Icon(LucideIcons.cloudOff),
          title: Text('A disabled row'),
          subtitle: Text('Nothing to do here while offline.'),
        ),
      ],
    );
  }
}

class _Callouts extends StatefulWidget {
  const new();

  @override
  State<_Callouts> createState() => _CalloutsState();
}

class _CalloutsState extends State<_Callouts> {
  bool _local = true;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const AppCallout(
          child: Text(
            'Before reading this guide, finish the Simple Cache guide.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        const AppCallout(
          tone: AppTone.caution,
          title: 'Important',
          child: Text(
            'The kinds parameter only affects the pull phase; push always '
            'sends every queued operation.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        const AppCallout(
          tone: AppTone.info,
          child: Text(
            'Last attempt: no connection to the server. That is not this '
            'item\'s fault, so it was not counted.',
          ),
        ),
        const _Label('Merge editor: pick a side per field'),
        Row(
          crossAxisAlignment: .start,
          children: [
            Expanded(
              child: AppChoiceCard(
                label: 'Local',
                icon: LucideIcons.smartphone,
                value: 'Buy oat milk',
                selected: _local,
                onTap: () => setState(() => _local = true),
              ),
            ),
            const SizedBox(width: AppTokens.spaceSm),
            Expanded(
              child: AppChoiceCard(
                label: 'Server',
                icon: LucideIcons.server,
                value: 'Buy oat milk and bread',
                selected: !_local,
                onTap: () => setState(() => _local = false),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Results extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    void noop() {}
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const AppResultRow(
          id: 'S1',
          title: 'An edit made offline reaches the server',
          state: AppResultState.notRun,
          expectation: 'The outbox empties after one sync.',
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const AppResultRow(
          id: 'S2',
          title: 'A 503 never makes an item stuck',
          state: AppResultState.running,
          expectation: 'Attempts stay at 0 while the server is down.',
        ),
        const SizedBox(height: AppTokens.spaceMd),
        AppResultRow(
          id: 'S3',
          title: 'Two devices edit one todo',
          state: AppResultState.pass,
          expectation: 'The second push is a conflict; nothing is lost.',
          details: 'conflict on todos/7f3a…, resolved with merge in 142 ms',
          onRun: noop,
        ),
        const SizedBox(height: AppTokens.spaceMd),
        AppResultRow(
          id: 'S4',
          title: 'A rejected item does not block the queue',
          state: AppResultState.fail,
          expectation: 'Everything else keeps syncing.',
          details: 'expected 0 pending, found 4 (todos/…, notes/…)',
          onRun: noop,
        ),
      ],
    );
  }
}

class _EmptyStates extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        AppEmptyState(
          icon: LucideIcons.listTodo,
          title: 'No todos yet',
          message:
              'Add one: it is saved here first and sent when you are '
              'online.',
          action: FilledButton.icon(
            onPressed: () {},
            icon: const Icon(LucideIcons.plus),
            label: const Text('Add todo'),
          ),
        ),
        AppEmptyState.error(
          title: 'Could not load the todos',
          message: 'The database did not open. Nothing was lost.',
          action: OutlinedButton(
            onPressed: () {},
            child: const Text('Try again'),
          ),
        ),
      ],
    );
  }
}

/// The rule of transient states, to try: work and reads that end within the
/// delay, and ones that last; a card that grows.
/// `AppPager` with four pages of different heights — the pages of a sync
/// run's sheet, one record each.
class _Pager extends StatefulWidget {
  const new();

  @override
  State<_Pager> createState() => _PagerState();
}

class _PagerState extends State<_Pager> {
  int _index = 0;

  static const _pages = [
    ('Sent', 'Created on the server', 'This device created it and sent it.'),
    (
      'Settled',
      'Conflict — the other device\'s version kept',
      'serverWins keeps the server\'s version, every field of it: the edit '
          'made here is dropped, and the row reads as the other device wrote '
          'it.',
    ),
    ('Changed', 'Changed by device B', 'Device B changed title and priority.'),
    ('Deleted', 'Deleted by device B', 'The pull brought its tombstone.'),
  ];

  @override
  Widget build(BuildContext context) => AppCard(
    child: AppPager(
      count: _pages.length,
      index: _index,
      itemLabel: 'Operation',
      onChanged: (index) => setState(() => _index = index),
      itemBuilder: (context, index) {
        final (verdict, headline, story) = _pages[index];
        return Column(
          crossAxisAlignment: .stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppStamp(verdict, tone: AppTone.info),
            ),
            const SizedBox(height: AppTokens.spaceSm),
            Text(headline, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppTokens.spaceXs),
            Text(story),
          ],
        );
      },
    ),
  );
}

class _Transients extends StatefulWidget {
  const new();

  @override
  State<_Transients> createState() => _TransientsState();
}

class _TransientsState extends State<_Transients> {
  bool _reading = false;
  bool _read = false;
  bool _grown = false;

  static Future<void> _work(Duration duration) =>
      Future<void>.delayed(duration);

  Future<void> _readFor(Duration duration) async {
    setState(() {
      _reading = true;
      _read = false;
    });
    await Future<void>.delayed(duration);
    if (mounted) {
      setState(() {
        _reading = false;
        _read = true;
      });
    }
  }

  Widget _button(String label, Duration duration) => AppBusyButton(
    onPressed: () => _work(duration),
    builder: (context, onPressed, busy) => OutlinedButton.icon(
      onPressed: onPressed,
      icon: AppButtonProgress(
        busy: busy,
        child: const Icon(LucideIcons.upload),
      ),
      label: Text(label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const _Label('A button that waits: its own progress, in place'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            _button('Work of 30 ms', const Duration(milliseconds: 30)),
            _button('Work of 2 s', const Duration(seconds: 2)),
          ],
        ),
        const SizedBox(height: AppTokens.spaceLg),
        const _Label('A region that is read: nothing, the stamp, the content'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            OutlinedButton(
              onPressed: () =>
                  unawaited(_readFor(const Duration(milliseconds: 30))),
              child: const Text('Read in 30 ms'),
            ),
            OutlinedButton(
              onPressed: () => unawaited(_readFor(const Duration(seconds: 2))),
              child: const Text('Read in 2 s'),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceSm),
        AppCard(
          raised: false,
          child: AppPending(
            pending: _reading,
            label: 'Loading the list',
            builder: (_) => Text(
              _read ? 'Here it is: 3 todos.' : 'Nothing read yet.',
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ),
        const SizedBox(height: AppTokens.spaceLg),
        const _Label('A surface that changes height: its edge follows'),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            onPressed: () => setState(() => _grown = !_grown),
            child: Text(_grown ? 'Shrink it' : 'Grow it'),
          ),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        AppCard(
          child: Text(
            _grown
                ? 'A card whose content grows moves its edge over 160 ms '
                      'instead of jumping — the rows below it slide. A '
                      'window that is resized, or the keyboard, is followed '
                      'at once; with reduced motion, everything is.'
                : 'A card.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        const SizedBox(height: AppTokens.spaceLg),
        const _Label('The pill, settled: "Syncing" only for a sync that lasts'),
        const Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            AppStatusPill(connection: AppConnection.syncing, pending: 2),
          ],
        ),
      ],
    );
  }
}

const _dartSample = '''
final engine = SyncEngine(
  db: db,
  transport: RestTransport(base: Uri.parse('https://api.example.com')),
  tables: [todoSync],
);

// Read locally; write locally and to the outbox; sync when ready.
await engine.sync(); // pushes, then pulls — 42 changes in 1 round trip
''';

const _yamlSample = '''
dependencies:
  offline_first_sync_drift: ^0.3.0
  drift: ^2.35.0
''';

class _Code extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: .stretch,
      children: [
        AppCodeBlock(code: _dartSample, language: 'dart', title: 'main.dart'),
        SizedBox(height: AppTokens.spaceLg),
        AppCodeBlock(
          code: _yamlSample,
          language: 'yaml',
          title: 'pubspec.yaml',
        ),
        SizedBox(height: AppTokens.spaceLg),
        AppCodeBlock(
          code: 'dart run build_runner build --delete-conflicting-outputs',
          language: 'bash',
        ),
      ],
    );
  }
}

const _markdownSample = r'''
# Quick Start

Create a Drift table and apply the `SyncColumns` mixin, which adds
`updatedAt`, `deletedAt` and `deletedAtLocal`. See [Conflict
Resolution](./conflict-resolution.md) for what happens when two devices
disagree.

## Registering tables

- `kind` — the entity name on the server
- `table` — the Drift table
  - nested: a second level
- `fromJson` / `toJson`

1. Queue the write.
2. Push when online.

| Parameter | Type | Required | Description |
|---|---|---|---|
| `kind` | `String` | yes | Entity name on the server |
| `getUpdatedAt` | `DateTime Function(T)?` | no | Get `updatedAt` (defaults to the `updatedAt` field of the row) |

> **Important:** `fullResync()` does not accept a `kinds` parameter.

> Before reading this guide, finish the Simple Cache guide.

### Code

```dart
await engine.sync(kinds: {'todos'});
```

---

That is all.
''';

class _Markdown extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    // Selectable as the docs page is — through the design's area, not
    // markdown_widget's own, which is a Tab stop without a node.
    return AppSelectionArea(
      child: MarkdownBlock(
        data: _markdownSample,
        selectable: false,
        config: AppMarkdownStyle.of(context, onLinkTap: (_) {}),
        generator: AppMarkdownStyle.generator(),
      ),
    );
  }
}

class _Overlays extends StatelessWidget {
  const new({
    required this.onOpenSheet,
    required this.onOpenPicker,
    required this.onOpenDialog,
  });

  final VoidCallback? onOpenSheet;
  final VoidCallback? onOpenPicker;
  final VoidCallback? onOpenDialog;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: .start,
      children: [
        const _Label('Toasts'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            OutlinedButton(
              onPressed: () => AppToast.show(
                context,
                'Synced',
                kind: AppToastKind.success,
                detail: '3 sent, 2 received — next automatic sync in 30 s',
              ),
              child: const Text('Success'),
            ),
            OutlinedButton(
              onPressed: () => AppToast.show(context, 'Log cleared'),
              child: const Text('Info'),
            ),
            OutlinedButton(
              onPressed: () => AppToast.show(
                context,
                'Deleted here',
                kind: AppToastKind.warning,
                detail: 'The server still has it until the delete is sent.',
              ),
              child: const Text('Warning'),
            ),
            OutlinedButton(
              onPressed: () => AppToast.show(
                context,
                'Sync failed',
                kind: AppToastKind.error,
                detail: 'Your changes are still queued.',
              ),
              child: const Text('Error'),
            ),
          ],
        ),
        const _Label('Sheets and dialogs'),
        Text(
          'Every sheet and every dialog is a route with a path of its own, '
          'pushed over the page on screen: back closes it, a refresh brings '
          'it back, a link opens it.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceSm),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            FilledButton.icon(
              onPressed: onOpenSheet,
              icon: const Icon(LucideIcons.route),
              label: const Text('Open a sheet route'),
            ),
            OutlinedButton.icon(
              onPressed: onOpenPicker,
              icon: const Icon(LucideIcons.listFilter),
              label: const Text('Open a picker route'),
            ),
            OutlinedButton.icon(
              onPressed: onOpenDialog,
              icon: const Icon(LucideIcons.messageSquareWarning),
              label: const Text('Open a dialog route'),
            ),
          ],
        ),
      ],
    );
  }
}

class _SearchPaletteDemo extends StatefulWidget {
  const new();

  @override
  State<_SearchPaletteDemo> createState() => _SearchPaletteDemoState();
}

class _SearchPaletteDemoState extends State<_SearchPaletteDemo> {
  final _field = TextEditingController(text: 'outbox');
  int _active = 0;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final data = AppTypography.of(context).data
        .copyWith(color: colors.inkMuted);
    void noop() {}
    const hits = [
      ('Outbox', 'Sync engine', '… every write waits in the outbox until …'),
      ('Outbox indexes', 'Migration', '… the outbox gained two indexes in …'),
      ('Pull cursors', 'Sync engine', '… the outbox is sent before a pull …'),
    ];
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        const _Label('The trigger, in the masthead of every page'),
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: .center,
          children: [
            AppSearchTrigger(
              onPressed: noop,
              shortcut: AppKeyHint.command('K'),
            ),
            AppSearchTrigger(onPressed: noop, compact: true),
          ],
        ),
        const _Label('Keys'),
        Wrap(
          spacing: AppTokens.spaceSm,
          runSpacing: AppTokens.spaceSm,
          children: [
            AppKeyHint(AppKeyHint.command('K')),
            const AppKeyHint('/'),
            const AppKeyHint('↑'),
            const AppKeyHint('↓'),
            const AppKeyHint('↵'),
            const AppKeyHint('esc'),
          ],
        ),
        const _Label('The palette: a route over the page, on a flat scrim'),
        SizedBox(
          height: 380,
          child: ColoredBox(
            color: colors.scrim,
            child: Padding(
              padding: const .all(AppTokens.spaceMd),
              child: Align(
                alignment: .topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppTokens.sheetMaxWidth,
                  ),
                  child: AppPalette(
                    field: AppPaletteInput(
                      controller: _field,
                      hintText: 'Search the docs…',
                      autofocus: false,
                      onClose: noop,
                    ),
                    filters: Wrap(
                      spacing: AppTokens.spaceSm,
                      children: [
                        ChoiceChip(
                          label: const Text('Best match'),
                          selected: true,
                          showCheckmark: false,
                          onSelected: (_) {},
                        ),
                        ChoiceChip(
                          label: const Text('Newest first'),
                          selected: false,
                          showCheckmark: false,
                          onSelected: (_) {},
                        ),
                      ],
                    ),
                    body: ListView(
                      shrinkWrap: true,
                      padding: const .symmetric(vertical: AppTokens.spaceXs),
                      children: [
                        for (final (index, (page, section, snippet))
                            in hits.indexed)
                          MouseRegion(
                            onHover: (_) => setState(() => _active = index),
                            child: AppListRow(
                              showDivider: false,
                              selected: index == _active,
                              leading: const Icon(
                                LucideIcons.fileSearch,
                                size: AppTokens.iconMd,
                              ),
                              title: Text.rich(
                                TextSpan(
                                  children: [
                                    AppSearchMark.span(
                                      context,
                                      _segments(page, 'outbox'),
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    TextSpan(
                                      text: ' › $section',
                                      style: TextStyle(color: colors.inkMuted),
                                    ),
                                  ],
                                ),
                              ),
                              subtitle: AppSearchMark(
                                segments: _segments(snippet, 'outbox'),
                                maxLines: 2,
                              ),
                              trailing: index == _active
                                  ? const AppKeyHint('↵')
                                  : null,
                              onTap: () => setState(() => _active = index),
                            ),
                          ),
                      ],
                    ),
                    footer: Text(
                      '2 pages · 1.4 ms',
                      textAlign: .end,
                      style: data,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: .stretch,
      children: [
        AppSyncDiagram(),
        SizedBox(height: AppTokens.spaceLg),
        AppSyncDiagram(scene: AppSyncScene.multi),
      ],
    );
  }
}

// The demo's window, its tabs and its navigation.

const _demoSections = [
  AppSidebarSection(
    title: 'Demo',
    items: [
      AppSidebarItem(
        id: 'todos',
        label: 'Todos',
        icon: LucideIcons.listTodo,
        selectedIcon: LucideIcons.listChecks,
        badges: [AppSidebarBadge.pending(3), AppSidebarBadge.conflicts(1)],
      ),
      AppSidebarItem(
        id: 'notes',
        label: 'Notes',
        icon: LucideIcons.stickyNote,
        selectedIcon: LucideIcons.notebookPen,
        badges: [AppSidebarBadge.pending(1)],
      ),
      AppSidebarItem(id: 'search', label: 'Search', icon: LucideIcons.search),
    ],
  ),
  AppSidebarSection(
    title: 'Look inside',
    // On a phone's bar, one entry: its sheet lists the lab and the log.
    barEntry: AppSidebarItem(
      id: 'inside',
      label: 'Look inside',
      icon: LucideIcons.telescope,
    ),
    items: [
      AppSidebarItem(id: 'lab', label: 'Lab', icon: LucideIcons.flaskConical),
      AppSidebarItem(
        id: 'log',
        label: 'Sync log',
        icon: LucideIcons.history,
        badges: [AppSidebarBadge(kind: AppStatusKind.retrying, count: 2)],
      ),
    ],
  ),
];

final _demoItems = [for (final section in _demoSections) ...section.items];

/// The tabs of the gallery's demos: the five sections pinned, seven items
/// open — twelve, more than a strip shows at once.
class _DemoTabs {
  new()
    : tabs = [
        for (final item in _demoItems)
          AppTab(id: item.id, label: item.label, icon: item.icon, pinned: true),
        const AppTab(
          id: 'todo:1',
          label: 'Buy oat milk before the shop closes',
          icon: LucideIcons.squareCheck,
          dirty: true,
        ),
        const AppTab(
          id: 'todo:2',
          label: 'Call the plumber',
          icon: LucideIcons.squareCheck,
        ),
        const AppTab(
          id: 'note:3',
          label: 'Quarterly report draft',
          icon: LucideIcons.notebookPen,
        ),
        const AppTab(
          id: 'todo:4',
          label: 'Settle the conflict on todo 42',
          icon: LucideIcons.squareCheck,
        ),
        const AppTab(
          id: 'todo:5',
          label: 'Renew the passport',
          icon: LucideIcons.squareCheck,
        ),
        const AppTab(
          id: 'note:6',
          label: 'Meeting notes — Monday',
          icon: LucideIcons.notebookPen,
          dirty: true,
        ),
        const AppTab(
          id: 'note:7',
          label: 'Grocery list',
          icon: LucideIcons.notebookPen,
        ),
      ],
      activeId = 'note:7';

  List<AppTab> tabs;
  String activeId;
  int _next = 8;

  AppTab get active => tabs.firstWhere((tab) => tab.id == activeId);

  /// The section the active tab belongs to, for the navigation.
  String get section {
    if (active.pinned) return activeId;
    return activeId.startsWith('note') ? 'notes' : 'todos';
  }

  void select(String id) => activeId = id;

  /// Closing the active tab activates its neighbour to the right, or to
  /// the left when it was the last.
  void close(String id) {
    final index = tabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return;
    tabs = [...tabs]..removeAt(index);
    if (activeId == id) {
      activeId = tabs[math.min(index, tabs.length - 1)].id;
    }
  }

  void add() {
    final id = 'todo:${_next++}';
    tabs = [
      ...tabs,
      AppTab(
        id: id,
        label: 'New todo',
        icon: LucideIcons.squareCheck,
        dirty: true,
      ),
    ];
    activeId = id;
  }
}

class _Window extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'The demo opens in a window inside the site: the site\'s masthead '
        'stays above it, the demo\'s pills, tabs and navigation live in it. '
        'Each preview below is a browser window of that width, scaled to '
        'the column; try the tabs, the sidebar and the window buttons.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      const _Viewport(
        label: 'Desktop · 1440: the window stops at 1280, centered',
        size: Size(1440, 820),
        child: _WindowDemo(),
      ),
      const _Viewport(
        label: 'Tablet · 900: the sidebar as a rail',
        size: Size(900, 640),
        child: _WindowDemo(),
      ),
      const _Viewport(
        label: 'Phone · 390: a bottom bar, the pills on a second line',
        size: Size(390, 760),
        child: _WindowDemo(),
      ),
      const _Viewport(
        label: 'Maximized · 1024: the whole viewport, no masthead',
        size: Size(1024, 640),
        child: _WindowDemo(maximized: true),
      ),
    ],
  );
}

class _WindowRow extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'Several windows on one page, a device each — the demo opens one '
        'per device, so the sync between them can be watched. The row '
        'decides how many fit side by side; the switcher lists every one '
        'when some do not. A tap puts you in a window: it is lifted, the '
        'others lie lower. Try "New device", close, maximize.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      const _Viewport(
        label: 'Desktop · 1440: three windows, 12 px between the outlines',
        size: Size(1440, 560),
        child: _WindowRowDemo(devices: ['A', 'B', 'C']),
      ),
      const _Viewport(
        label: 'Tablet · 900: two shown, the third on the switcher',
        size: Size(900, 560),
        child: _WindowRowDemo(devices: ['A', 'B', 'C']),
      ),
      const _Viewport(
        label: 'Phone · 390: one window, the switcher over it',
        size: Size(390, 640),
        child: _WindowRowDemo(devices: ['A', 'B']),
      ),
    ],
  );
}

/// A page of windows, one per device: focus, "New device", close and
/// maximize all work.
class _WindowRowDemo extends StatefulWidget {
  const new({required this.devices});

  final List<String> devices;

  @override
  State<_WindowRowDemo> createState() => _WindowRowDemoState();
}

class _WindowRowDemoState extends State<_WindowRowDemo> {
  late final List<String> _open = [...widget.devices];
  late String _focused = _open.first;
  late final List<String> _recent = [..._open];
  String? _maximized;

  void _focus(String id) {
    if (_maximized != null && _maximized != id) _maximized = null;
    _focused = id;
    _recent
      ..remove(id)
      ..insert(0, id);
  }

  void _add() {
    const ids = ['A', 'B', 'C'];
    final id = ids.firstWhere((id) => !_open.contains(id));
    _open
      ..add(id)
      ..sort();
    _recent.add(id);
    _focus(id);
  }

  void _close(String id) {
    final index = _open.indexOf(id);
    _open.remove(id);
    _recent.remove(id);
    if (_maximized == id) _maximized = null;
    if (_focused == id) _focus(_open[math.min(index, _open.length - 1)]);
  }

  @override
  Widget build(BuildContext context) {
    // At most three, as the demo opens.
    final full = _open.length >= 3;
    return ColoredBox(
      color: AppColors.of(context).paper,
      child: AppWindowRow(
        focusedId: _focused,
        recentIds: _recent,
        maximizedId: _maximized,
        onFocus: (id) => setState(() => _focus(id)),
        onNew: full ? null : () => setState(_add),
        newTooltip: 'New device',
        items: [
          for (final id in _open)
            AppWindowRowItem(
              id: id,
              label: 'Device $id',
              child: AppWindow(
                title: 'Todo sync',
                logo: const AppLogo.mark(size: 24),
                leading: [AppStamp('Device $id', icon: LucideIcons.smartphone)],
                maximized: _maximized == id,
                onMaximizedChanged: (value) =>
                    setState(() => _maximized = value ? id : null),
                onClose: _open.length < 2
                    ? null
                    : () => setState(() => _close(id)),
                closeTooltip: 'Close Device $id',
                onNew: full ? null : () => setState(_add),
                newTooltip: 'New device',
                body: const _DemoBody(
                  tab: AppTab(
                    id: 'todos',
                    label: 'Todos',
                    icon: LucideIcons.listTodo,
                    pinned: true,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Menus extends StatefulWidget {
  const new();

  @override
  State<_Menus> createState() => _MenusState();
}

class _MenusState extends State<_Menus> {
  String _last = 'Nothing picked yet';
  int _open = 1;

  List<AppMenuEntry> _entries() => [
    const AppMenuHeading('Devices on this page'),
    for (var i = 0; i < _open; i++)
      AppMenuItem(
        label: 'Device ${String.fromCharCode(65 + i)}',
        icon: LucideIcons.smartphone,
        selected: i == 0,
        onSelected: () => setState(
          () => _last = 'Went to Device ${String.fromCharCode(65 + i)}',
        ),
      ),
    if (_open < 3) ...[
      const AppMenuDivider(),
      AppMenuItem(
        label: 'Open device ${String.fromCharCode(65 + _open)}',
        icon: LucideIcons.plus,
        onSelected: () => setState(() {
          _last = 'Opened Device ${String.fromCharCode(65 + _open)}';
          _open++;
        }),
      ),
    ],
    if (_open > 1) ...[
      const AppMenuDivider(),
      AppMenuItem(
        label: 'Close device ${String.fromCharCode(64 + _open)}',
        icon: LucideIcons.x,
        destructive: true,
        onSelected: () => setState(() {
          _last = 'Closed Device ${String.fromCharCode(64 + _open)}';
          _open--;
        }),
      ),
    ],
    const AppMenuItem(label: 'Disabled: nothing to do', icon: LucideIcons.ban),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'A right-click or a long-press on the card, the menu key or '
          'Shift+F10 on it, or the button opens the menu next to it: ↑ and '
          '↓ move, Enter picks, Esc closes and gives the focus back. On a '
          'phone the same entries open as a sheet route — shown below as '
          'its body.',
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: AppTokens.spaceMd),
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceMd,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AppMenu(
              entries: _entries,
              placement: AppMenuPlacement.end,
              semanticLabel: 'Devices',
              child: AppCard(
                onTap: () => setState(() => _last = 'A tap: the card itself'),
                semanticLabel: 'App — its menu on a right-click',
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.listChecks),
                    SizedBox(width: AppTokens.spaceSm),
                    Flexible(child: Text('App — right-click or long-press')),
                  ],
                ),
              ),
            ),
            AppMenu(
              entries: _entries,
              semanticLabel: 'Devices',
              builder: (context, toggle) => OutlinedButton.icon(
                onPressed: toggle,
                icon: const Icon(LucideIcons.chevronDown),
                label: const Text('Its button'),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceSm),
        Text(_last, style: AppTypography.of(context).data),
        const _Label('On a phone: the sheet route\'s body'),
        DecoratedBox(
          decoration: AppDecorations.raised(
            AppColors.of(context),
            radius: AppTokens.radiusLg,
            depth: AppTokens.shadowLg,
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppTokens.spaceMd),
            child: AppMenuSheetList(entries: _entries()),
          ),
        ),
      ],
    );
  }
}

/// A browser window of [size] — the page at that width — scaled down to
/// fit the column.
class _Viewport extends StatelessWidget {
  const new({required this.label, required this.size, required this.child});

  final String label;
  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Label(label),
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = math.min(
              1.0,
              (constraints.maxWidth - 2 * AppTokens.borderWidth) / size.width,
            );
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: colors.ink,
                    width: AppTokens.borderWidth,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppTokens.borderWidth),
                  child: SizedBox(
                    width: size.width * scale,
                    height: size.height * scale,
                    child: ClipRect(
                      child: FittedBox(
                        alignment: Alignment.topLeft,
                        child: SizedBox.fromSize(
                          size: size,
                          child: MediaQuery(
                            data: MediaQuery.of(context).copyWith(
                              size: size,
                              padding: EdgeInsets.zero,
                              viewPadding: EdgeInsets.zero,
                              viewInsets: EdgeInsets.zero,
                            ),
                            child: child,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// A page of the site with the demo's window on it: the site's masthead
/// over the window, gone while the window is maximized.
class _WindowDemo extends StatefulWidget {
  const new({this.maximized = false});

  final bool maximized;

  @override
  State<_WindowDemo> createState() => _WindowDemoState();
}

class _WindowDemoState extends State<_WindowDemo> {
  final _tabs = _DemoTabs();
  late bool _maximized = widget.maximized;
  bool? _collapsed;

  @override
  Widget build(BuildContext context) {
    final window = AppWindow(
      title: 'Todo sync',
      logo: const AppLogo.mark(size: 24),
      leading: [
        const AppStamp('Pixel 8', icon: LucideIcons.smartphone),
        ActionChip(
          avatar: const Icon(LucideIcons.userRound),
          label: const Text('ayse'),
          tooltip: 'Signed in as ayse',
          onPressed: () => AppToast.show(context, 'Signed in as ayse'),
        ),
      ],
      trailing: const [
        AppStamp('Online', tone: AppTone.positive, icon: LucideIcons.wifi),
      ],
      maximized: _maximized,
      onMaximizedChanged: (value) => setState(() => _maximized = value),
      onClose: () => AppToast.show(
        context,
        'Back to the site',
        detail:
            'Closing the window leaves the demo for the page it came '
            'from.',
      ),
      closeTooltip: 'Back to the site',
      tabStrip: AppTabStrip(
        tabs: _tabs.tabs,
        activeId: _tabs.activeId,
        onSelect: (id) => setState(() => _tabs.select(id)),
        onClose: (id) => setState(() => _tabs.close(id)),
        shortcutHint: '⌘W',
        actions: [
          AppIconButton(
            tooltip: 'New todo',
            onPressed: () => setState(_tabs.add),
            icon: const Icon(LucideIcons.plus),
          ),
        ],
      ),
      sidebar: AppSidebar(
        sections: _demoSections,
        selectedId: _tabs.section,
        onSelected: (id) => setState(() => _tabs.select(id)),
        collapsed: _collapsed,
        onCollapsedChanged: (value) => setState(() => _collapsed = value),
      ),
      bottomBar: AppWindowBottomBar(
        items: _demoItems,
        selectedId: _tabs.section,
        onSelected: (id) => setState(() => _tabs.select(id)),
      ),
      body: _DemoBody(tab: _tabs.active),
    );
    return Scaffold(
      appBar: _maximized
          ? null
          : AppMasthead(
              title: const AppLogo(),
              search: AppIconButton(
                tooltip: 'Search the docs',
                onPressed: () {},
                icon: const Icon(LucideIcons.search),
              ),
            ),
      body: window,
    );
  }
}

/// What the gallery's window shows: the active tab's name and a few rows.
class _DemoBody extends StatelessWidget {
  const new({required this.tab});

  final AppTab tab;

  @override
  Widget build(BuildContext context) => ListView(
    primary: false,
    padding: const EdgeInsets.fromLTRB(
      AppTokens.spaceMd,
      AppTokens.spaceMd,
      AppTokens.spaceMd,
      AppTokens.spaceLg,
    ),
    children: [
      AppSectionHeader(
        eyebrow: tab.pinned ? 'Section' : 'Tab',
        title: tab.label,
      ),
      const SizedBox(height: AppTokens.spaceSm),
      const AppListRow(
        leading: Icon(LucideIcons.square),
        title: Text('Buy oat milk'),
        meta: AppStatusChip(
          kind: AppStatusKind.queued,
          label: 'Changes not sent yet',
          dense: true,
        ),
      ),
      const AppListRow(
        leading: Icon(LucideIcons.squareCheck),
        title: Text('Call the plumber'),
        meta: AppStatusChip(kind: AppStatusKind.synced, dense: true),
      ),
      const AppListRow(
        leading: Icon(LucideIcons.square),
        title: Text('Settle the conflict on todo 42'),
        meta: AppStatusChip(
          kind: AppStatusKind.conflict,
          label: 'Conflict — needs your decision',
          dense: true,
        ),
      ),
      const SizedBox(height: AppTokens.spaceMd),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          onPressed: () => AppToast.show(
            context,
            'Synced',
            kind: AppToastKind.success,
            detail: 'A toast of the demo shows inside its window.',
          ),
          icon: const Icon(LucideIcons.refreshCw),
          label: const Text('Sync now'),
        ),
      ),
    ],
  );
}

class _Tabs extends StatefulWidget {
  const new();

  @override
  State<_Tabs> createState() => _TabsState();
}

class _TabsState extends State<_Tabs> {
  final _tabs = _DemoTabs();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: colors.ink, width: AppTokens.borderWidth),
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppTokens.borderWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTabStrip(
                  tabs: _tabs.tabs,
                  activeId: _tabs.activeId,
                  onSelect: (id) => setState(() => _tabs.select(id)),
                  onClose: (id) => setState(() => _tabs.close(id)),
                  shortcutHint: '⌘W',
                  actions: [
                    AppIconButton(
                      tooltip: 'New todo',
                      onPressed: () => setState(_tabs.add),
                      icon: const Icon(LucideIcons.plus),
                    ),
                  ],
                ),
                ColoredBox(
                  color: colors.paper,
                  child: Padding(
                    padding: const EdgeInsets.all(AppTokens.spaceMd),
                    child: Text(
                      'On screen: ${_tabs.active.label}',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppTokens.spaceSm),
        Text(
          'Twelve tabs: the five sections pinned, seven items open, two of '
          'them with unsaved changes. The strip scrolls, the active tab '
          'scrolls into view; ×, a middle click or Delete closes a tab, '
          '"+" opens one more.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _Navigation extends StatefulWidget {
  const new();

  @override
  State<_Navigation> createState() => _NavigationState();
}

class _NavigationState extends State<_Navigation> {
  String _selected = 'todos';
  bool _firstCollapsed = false;
  bool _secondCollapsed = true;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    Widget framed(Widget child, {double? height}) => DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: colors.ink, width: AppTokens.borderWidth),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.borderWidth),
        child: SizedBox(height: height, child: child),
      ),
    );
    void select(String id) => setState(() => _selected = id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceMd,
          children: [
            framed(
              AppSidebar(
                sections: _demoSections,
                selectedId: _selected,
                onSelected: select,
                collapsed: _firstCollapsed,
                onCollapsedChanged: (value) =>
                    setState(() => _firstCollapsed = value),
              ),
              height: 420,
            ),
            framed(
              AppSidebar(
                sections: _demoSections,
                selectedId: _selected,
                onSelected: select,
                collapsed: _secondCollapsed,
                onCollapsedChanged: (value) =>
                    setState(() => _secondCollapsed = value),
              ),
              height: 420,
            ),
          ],
        ),
        const _Label('On a phone: the same items at the window\'s foot'),
        SizedBox(
          width: double.infinity,
          child: framed(
            AppWindowBottomBar(
              items: _demoItems,
              selectedId: _selected,
              onSelected: select,
            ),
          ),
        ),
        const _Label(
          'Past five: a group is one entry (ofSections) — its sheet route '
          'lists the rest; here it picks the lab',
        ),
        SizedBox(
          width: double.infinity,
          child: framed(
            AppWindowBottomBar.ofSections(
              sections: _demoSections,
              selectedId: _selected,
              onSelected: (id) => select(id == 'inside' ? 'lab' : id),
            ),
          ),
        ),
      ],
    );
  }
}
