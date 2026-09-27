import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:search_engine/search_engine.dart';

import 'design.dart';

/// Every token and component of the design system, in the current theme,
/// with a light/dark switch. The app routes it at `/design`.
///
/// Sheets and dialogs are routes, so the gallery does not open them itself:
/// it asks, through [onOpenSheet], [onOpenPicker] and [onOpenDialog], and
/// the app pushes its routes over `/design`. Without them the buttons are
/// off. Toasts, sheets and dialogs show in the app's theme; everything else
/// follows the switch.
class DesignGallery extends StatefulWidget {
  const DesignGallery({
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
                SliverList.list(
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
                    const _Section('Callouts and choices', null, _Callouts()),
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
  const _Header({required this.dark, required this.onDark});

  final bool dark;
  final ValueChanged<bool> onDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceLg,
        AppTokens.spaceMd,
        AppTokens.spaceMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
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
  const _Section(this.title, this.subtitle, this.child);

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceXl,
        AppTokens.spaceMd,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: AppTokens.spaceMd,
      bottom: AppTokens.spaceSm,
    ),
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
  const _Palette();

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
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
  const _Swatch({required this.name, required this.color, this.ratio});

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
              borderRadius: const BorderRadius.all(
                Radius.circular(AppTokens.radiusSm),
              ),
            ),
          ),
          const SizedBox(width: AppTokens.spaceSm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
  const _ToneSwatch({required this.tone});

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
        crossAxisAlignment: CrossAxisAlignment.start,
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
  const _Type();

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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (name, style) in roles)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTokens.spaceSm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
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
  const _Measures();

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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Label('Spacing'),
        for (final (name, value) in spaces)
          Padding(
            padding: const EdgeInsets.only(bottom: AppTokens.spaceXs),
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
                alignment: Alignment.center,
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
  const _Buttons();

  @override
  Widget build(BuildContext context) {
    void noop() {}
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              onPressed: noop,
              tooltip: 'Delete',
              icon: const Icon(LucideIcons.trash2),
            ),
            IconButton.filled(
              onPressed: noop,
              tooltip: 'Search lab',
              icon: const Icon(LucideIcons.flaskConical),
            ),
            IconButton.filledTonal(
              onPressed: noop,
              tooltip: 'Sync',
              icon: const Icon(LucideIcons.refreshCw),
            ),
            IconButton.outlined(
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
  const _Inputs();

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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const TextField(
          decoration: InputDecoration(
            labelText: 'Title',
            hintText: 'What needs doing?',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const TextField(
          decoration: InputDecoration(
            labelText: 'Another name',
            errorText: 'A user name is 1 to 32 letters, digits or _.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const TextField(
          enabled: false,
          decoration: InputDecoration(
            labelText: 'Disabled',
            helperText: 'Nothing to change here.',
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        const TextField(
          decoration: InputDecoration(
            hintText: 'Search the docs',
            prefixIcon: Icon(LucideIcons.search),
          ),
        ),
        const SizedBox(height: AppTokens.spaceMd),
        Wrap(
          spacing: AppTokens.spaceMd,
          runSpacing: AppTokens.spaceSm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Checkbox(
              value: _check,
              onChanged: (value) => setState(() => _check = value ?? false),
            ),
            Switch(
              value: _switch,
              onChanged: (value) => setState(() => _switch = value),
            ),
            RadioGroup<int>(
              groupValue: _radio,
              onChanged: (value) => setState(() => _radio = value ?? 0),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [Radio<int>(value: 0), Radio<int>(value: 1)],
              ),
            ),
          ],
        ),
        Slider(
          value: _slider,
          onChanged: (value) => setState(() => _slider = value),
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
          alignment: Alignment.centerLeft,
          child: CircularProgressIndicator(value: 0.62),
        ),
      ],
    );
  }
}

class _Chips extends StatefulWidget {
  const _Chips();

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
      crossAxisAlignment: CrossAxisAlignment.start,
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
            const AppStatusPill(connection: AppConnection.error, pending: 1),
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
          ],
        ),
      ],
    );
  }
}

class _Cards extends StatelessWidget {
  const _Cards();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          onTap: () {},
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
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
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '1 · No connection',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              const AppStamp('Armed', tone: AppTone.negative),
            ],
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
            padding: EdgeInsets.all(AppTokens.spaceMd),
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

class _Lists extends StatefulWidget {
  const _Lists();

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
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppSectionHeader(title: 'Todos', count: 1284, dense: true),
        AppListRow(
          leading: Checkbox(
            value: _done,
            onChanged: (value) => setState(() => _done = value ?? false),
          ),
          title: Text(
            'Buy oat milk before the shop closes',
            style: _done
                ? TextStyle(
                    decoration: TextDecoration.lineThrough,
                    color: c.inkMuted,
                  )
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
          trailing: IconButton(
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
  const _Callouts();

  @override
  State<_Callouts> createState() => _CalloutsState();
}

class _CalloutsState extends State<_Callouts> {
  bool _local = true;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
          crossAxisAlignment: CrossAxisAlignment.start,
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
  const _Results();

  @override
  Widget build(BuildContext context) {
    void noop() {}
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
  const _EmptyStates();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
  offline_first_sync_drift: ^0.2.4
  drift: ^2.35.0
''';

class _Code extends StatelessWidget {
  const _Code();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
  const _Markdown();

  @override
  Widget build(BuildContext context) {
    return MarkdownBlock(
      data: _markdownSample,
      config: AppMarkdownStyle.of(context, onLinkTap: (_) {}),
      generator: AppMarkdownStyle.generator(),
    );
  }
}

class _Overlays extends StatelessWidget {
  const _Overlays({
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
      crossAxisAlignment: CrossAxisAlignment.start,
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

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSyncDiagram(),
        SizedBox(height: AppTokens.spaceLg),
        AppSyncDiagram(scene: AppSyncScene.multi),
      ],
    );
  }
}
