import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/list_row.dart';
import 'package:docs_example/design/src/components/section_header.dart'
    show groupDigits;
import 'package:docs_example/design/src/components/status.dart';
import 'package:docs_example/design/src/components/window.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A count next to a section in the window's navigation — changes waiting
/// to be sent, conflicts waiting for a decision — printed as a sync-state
/// chip of its [kind].
@immutable
class AppSidebarBadge {
  const new({required this.kind, required this.count, this.label});

  /// Changes of the section waiting in the outbox: a sky `queued` chip.
  const new pending(this.count, {this.label}) : kind = AppStatusKind.queued;

  /// Conflicts of the section waiting for a decision: a pink `conflict`
  /// chip.
  const new conflicts(this.count, {this.label}) : kind = AppStatusKind.conflict;

  final AppStatusKind kind;

  /// Nothing shows while it is 0.
  final int count;

  /// The count in words, for the tooltip and a screen reader; see
  /// [description].
  final String? label;

  /// The count in words: [label], or "3 waiting to be sent", "1 conflict".
  String get description =>
      label ??
      switch (kind) {
        AppStatusKind.queued => '${groupDigits(count)} waiting to be sent',
        AppStatusKind.conflict =>
          count == 1 ? '1 conflict' : '${groupDigits(count)} conflicts',
        AppStatusKind.retrying => '${groupDigits(count)} waiting to retry',
        AppStatusKind.error =>
          count == 1 ? '1 stuck' : '${groupDigits(count)} stuck',
        AppStatusKind.synced => '${groupDigits(count)} synced',
        AppStatusKind.offline => '${groupDigits(count)} offline',
      };

  /// Which badge a rail shows when there is room for one: the one that
  /// needs the reader most.
  int get _urgency => switch (kind) {
    AppStatusKind.conflict => 5,
    AppStatusKind.error => 4,
    AppStatusKind.retrying => 3,
    AppStatusKind.queued => 2,
    AppStatusKind.offline => 1,
    AppStatusKind.synced => 0,
  };

  @override
  bool operator ==(Object other) =>
      other is AppSidebarBadge &&
      other.kind == kind &&
      other.count == count &&
      other.label == label;

  @override
  int get hashCode => Object.hash(kind, count, label);
}

/// One destination of the window's navigation: a section of the demo.
/// [AppSidebar] and [AppWindowBottomBar] draw the same items.
@immutable
class AppSidebarItem {
  const new({
    required this.id,
    required this.label,
    required this.icon,
    this.selectedIcon,
    this.badges = const <AppSidebarBadge>[],
    this.tooltip,
  });

  /// What the navigation reports when the item is picked.
  final String id;
  final String label;
  final IconData icon;

  /// The icon while the item is selected; [icon] when null.
  final IconData? selectedIcon;

  /// Counts shown with the item: pending pushes, conflicts.
  final List<AppSidebarBadge> badges;

  /// What hovering the collapsed item says; its label and its badges when
  /// null.
  final String? tooltip;
}

/// A group of [AppSidebarItem]s under an optional title.
@immutable
class AppSidebarSection {
  const new({this.title, required this.items, this.barEntry});

  /// Printed in capitals over the items (the docs sidebar's group titles);
  /// a hairline rule in its place on the rail.
  final String? title;
  final List<AppSidebarItem> items;

  /// The one entry that stands for the whole group on a phone's bottom bar
  /// ([AppWindowBottomBar.ofSections]) — picking it opens a sheet route of
  /// the group's [items] — so the bar keeps to five entries however many
  /// items the group gets. `null`: every item is an entry of its own. The
  /// sidebar and the rail are not affected.
  final AppSidebarItem? barEntry;
}

/// The badges with something to say, most urgent first.
List<AppSidebarBadge> _shown(List<AppSidebarBadge> badges) => [
  for (final badge in badges)
    if (badge.count > 0) badge,
]..sort((a, b) => b._urgency.compareTo(a._urgency));

/// What a screen reader hears after an item's name: its counts in words.
String? _describe(List<AppSidebarBadge> badges) {
  final shown = _shown(badges);
  return shown.isEmpty
      ? null
      : [for (final badge in shown) badge.description].join(', ');
}

/// The navigation column of the demo's window, on a tablet and a desktop:
/// the sections as the design's list rows, each with its counts as dense
/// sync-state chips — pending pushes, conflicts — the selected one marked
/// with the highlighter and an ink bar.
///
/// Collapsed it is a rail [AppTokens.windowRailWidth] wide: the icons, the
/// selected one on a yellow sticker, the most urgent count as a small
/// sticker on the icon, the name and the counts in the tooltip. With
/// [collapsed] null it follows the window: a rail below
/// [AppTokens.expandedBreakpoint], open from there on. The width changes
/// at once — column widths never animate. [onCollapsedChanged] adds the
/// button at its foot that asks for the other state.
///
/// A phone gets the same items in an [AppWindowBottomBar].
class AppSidebar extends StatelessWidget {
  const new({
    super.key,
    required this.sections,
    required this.selectedId,
    required this.onSelected,
    this.collapsed,
    this.onCollapsedChanged,
    this.semanticLabel = 'Sections',
  });

  final List<AppSidebarSection> sections;

  /// The item on screen; none when null or not among the items.
  final String? selectedId;
  final ValueChanged<String> onSelected;

  /// Whether it is the rail of icons; null follows the window's width.
  final bool? collapsed;

  /// Asked with the opposite of the state on screen by the button at the
  /// sidebar's foot. Null: no such button.
  final ValueChanged<bool>? onCollapsedChanged;

  /// What a screen reader calls this navigation.
  final String semanticLabel;

  /// Whether a sidebar with `collapsed: null` is a rail at [context]: when
  /// its window — or the browser, outside one — is narrower than
  /// [AppTokens.expandedBreakpoint].
  static bool collapsedByDefault(BuildContext context) =>
      (AppWindow.sizeOf(context) ?? AppWindowSize.of(context)) !=
      AppWindowSize.expanded;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final rail = collapsed ?? collapsedByDefault(context);
    final onCollapsedChanged = this.onCollapsedChanged;
    return Semantics(
      role: SemanticsRole.navigation,
      label: semanticLabel,
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: colors.paper,
        child: SizedBox(
          width: rail
              ? AppTokens.windowRailWidth
              : AppTokens.windowSidebarWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: rail ? _rail(context) : _open(context)),
              if (onCollapsedChanged != null)
                _CollapseToggle(collapsed: rail, onChanged: onCollapsedChanged),
            ],
          ),
        ),
      ),
    );
  }

  Widget _open(BuildContext context) {
    final colors = AppColors.of(context);
    final eyebrow = AppTypography.of(context).eyebrow
        .copyWith(color: colors.inkMuted);
    return ListView(
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSm),
      children: [
        for (final (index, section) in sections.indexed) ...[
          if (section.title != null)
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppTokens.spaceMd,
                index == 0 ? AppTokens.spaceSm : AppTokens.spaceLg,
                AppTokens.spaceMd,
                AppTokens.spaceXs,
              ),
              child: Semantics(
                container: true,
                header: true,
                child: Text(
                  section.title!.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: eyebrow,
                ),
              ),
            )
          else if (index > 0)
            const SizedBox(height: AppTokens.spaceMd),
          for (final item in section.items)
            _OpenItem(
              item: item,
              selected: item.id == selectedId,
              onTap: () => onSelected(item.id),
            ),
        ],
      ],
    );
  }

  Widget _rail(BuildContext context) {
    final colors = AppColors.of(context);
    return ListView(
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceSm),
      children: [
        for (final (index, section) in sections.indexed) ...[
          if (index > 0)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceMd,
                vertical: AppTokens.spaceSm,
              ),
              child: SizedBox(
                height: AppTokens.hairline,
                child: ColoredBox(color: colors.rule),
              ),
            ),
          for (final item in section.items)
            _RailItem(
              item: item,
              selected: item.id == selectedId,
              onTap: () => onSelected(item.id),
            ),
        ],
      ],
    );
  }
}

/// An item of the open sidebar: a dense list row with the icon, the name
/// and the counts as chips.
class _OpenItem extends StatelessWidget {
  const new({required this.item, required this.selected, required this.onTap});

  final AppSidebarItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badges = _shown(item.badges);
    return Semantics(
      container: true,
      button: true,
      value: _describe(item.badges),
      child: AppListRow(
        dense: true,
        selected: selected,
        showDivider: false,
        titleMaxLines: 1,
        leading: Icon(
          selected ? item.selectedIcon ?? item.icon : item.icon,
          size: AppTokens.iconMd,
        ),
        title: Text(item.label),
        // The counts are said once, as the row's value.
        trailing: badges.isEmpty
            ? null
            : ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(
                    end: AppTokens.spaceSm,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, badge) in badges.indexed) ...[
                        if (index > 0) const SizedBox(width: AppTokens.spaceXs),
                        AppStatusChip(
                          kind: badge.kind,
                          label: groupDigits(badge.count),
                          tooltip: badge.description,
                          dense: true,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        onTap: onTap,
      ),
    );
  }
}

/// An item of the rail: the icon on a sticker when selected, the most
/// urgent count on its corner, the rest in the tooltip.
class _RailItem extends StatefulWidget {
  const new({required this.item, required this.selected, required this.onTap});

  final AppSidebarItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_RailItem> createState() => _RailItemState();
}

class _RailItemState extends State<_RailItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final counts = _describe(item.badges);
    final shown = _shown(item.badges);
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      label: item.label,
      value: counts,
      child: Tooltip(
        message:
            item.tooltip ??
            (counts == null ? item.label : '${item.label} · $counts'),
        excludeFromSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (value) => setState(() => _hovered = value),
            onFocusChange: (value) => setState(() => _focused = value),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            child: SizedBox(
              height: AppTokens.minTarget + AppTokens.spaceSm,
              child: Center(
                child: _IconSticker(
                  icon: widget.selected
                      ? item.selectedIcon ?? item.icon
                      : item.icon,
                  selected: widget.selected,
                  hovered: _hovered,
                  focused: _focused,
                  badge: shown.isEmpty ? null : shown.first,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The foot of the sidebar: the button that collapses it to the rail or
/// opens it again.
class _CollapseToggle extends StatelessWidget {
  const new({required this.collapsed, required this.onChanged});

  final bool collapsed;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.rule, width: AppTokens.hairline),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.spaceXs),
        child: Align(
          alignment: collapsed
              ? Alignment.center
              : AlignmentDirectional.centerStart,
          child: IconButton(
            tooltip: collapsed ? 'Open the sidebar' : 'Collapse the sidebar',
            icon: Icon(
              collapsed
                  ? LucideIcons.panelLeftOpen
                  : LucideIcons.panelLeftClose,
            ),
            onPressed: () => onChanged(!collapsed),
          ),
        ),
      ),
    );
  }
}

/// The navigation of the demo's window on a phone: the sidebar's items in
/// a row under the body, over a 2 px ink rule — the selected one's icon on
/// a yellow sticker, the most urgent count on its corner. Five entries at
/// most: a group that would take it past five is one entry, which opens a
/// sheet route of the group's items ([ofSections]).
class AppWindowBottomBar extends StatelessWidget {
  const new({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.semanticLabel = 'Sections',
  });

  /// The bar of the sidebar's [sections]: the items of each, or the one
  /// entry of a section that has one ([AppSidebarSection.barEntry]) in
  /// their place — selected while one of its items is, and carrying their
  /// counts. Picking it reports the entry's id: its owner opens the sheet
  /// route that lists the section.
  factory ofSections({
    Key? key,
    required List<AppSidebarSection> sections,
    required String? selectedId,
    required ValueChanged<String> onSelected,
    String semanticLabel = 'Sections',
  }) {
    var selected = selectedId;
    final items = <AppSidebarItem>[];
    for (final section in sections) {
      final entry = section.barEntry;
      if (entry == null) {
        items.addAll(section.items);
        continue;
      }
      if (section.items.any((item) => item.id == selectedId)) {
        selected = entry.id;
      }
      items.add(
        AppSidebarItem(
          id: entry.id,
          label: entry.label,
          icon: entry.icon,
          selectedIcon: entry.selectedIcon,
          tooltip: entry.tooltip,
          badges: [...entry.badges, ..._summed(section.items)],
        ),
      );
    }
    return AppWindowBottomBar(
      key: key,
      items: items,
      selectedId: selected,
      onSelected: onSelected,
      semanticLabel: semanticLabel,
    );
  }

  /// The counts of [items], one badge a kind.
  static List<AppSidebarBadge> _summed(List<AppSidebarItem> items) {
    final counts = <AppStatusKind, int>{};
    for (final item in items) {
      for (final badge in item.badges) {
        counts[badge.kind] = (counts[badge.kind] ?? 0) + badge.count;
      }
    }
    return [
      for (final MapEntry(key: kind, value: count) in counts.entries)
        AppSidebarBadge(kind: kind, count: count),
    ];
  }

  /// The same items as the sidebar's, e.g.
  /// `[for (final section in sections) ...section.items]`.
  final List<AppSidebarItem> items;

  /// The item on screen; none when null or not among [items].
  final String? selectedId;
  final ValueChanged<String> onSelected;

  /// What a screen reader calls this navigation.
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      role: SemanticsRole.navigation,
      label: semanticLabel,
      container: true,
      explicitChildNodes: true,
      child: Material(
        color: colors.paper,
        shape: Border(
          top: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTokens.spaceXs,
            AppTokens.borderWidth + AppTokens.spaceXs,
            AppTokens.spaceXs,
            AppTokens.spaceXs,
          ),
          child: Row(
            children: [
              for (final item in items)
                Expanded(
                  child: _BarItem(
                    item: item,
                    selected: item.id == selectedId,
                    onTap: () => onSelected(item.id),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarItem extends StatefulWidget {
  const new({required this.item, required this.selected, required this.onTap});

  final AppSidebarItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_BarItem> createState() => _BarItemState();
}

class _BarItemState extends State<_BarItem> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final item = widget.item;
    final selected = widget.selected;
    final shown = _shown(item.badges);
    const radius = BorderRadius.all(Radius.circular(AppTokens.radiusSm));
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      value: _describe(item.badges),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onHover: (value) => setState(() => _hovered = value),
          onFocusChange: (value) => setState(() => _focused = value),
          customBorder: const RoundedRectangleBorder(borderRadius: radius),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          child: Container(
            constraints: const BoxConstraints(
              minHeight:
                  AppTokens.windowBottomBarHeight -
                  AppTokens.borderWidth -
                  2 * AppTokens.spaceXs,
            ),
            foregroundDecoration: _focused
                ? BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: colors.focus,
                      width: AppTokens.focusWidth,
                    ),
                  )
                : null,
            padding: const EdgeInsets.symmetric(vertical: AppTokens.spaceXs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _IconSticker(
                  icon: selected ? item.selectedIcon ?? item.icon : item.icon,
                  selected: selected,
                  hovered: _hovered,
                  focused: false,
                  badge: shown.isEmpty ? null : shown.first,
                  height: 28,
                ),
                const SizedBox(height: AppTokens.spaceXs),
                Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? colors.ink : colors.inkMuted,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A navigation icon: on the yellow sticker when selected, on the wash
/// when hovered, with a count sticker on its corner.
class _IconSticker extends StatelessWidget {
  const new({
    required this.icon,
    required this.selected,
    required this.hovered,
    required this.focused,
    required this.badge,
    this.height = 32,
  });

  final IconData icon;
  final bool selected;
  final bool hovered;
  final bool focused;
  final AppSidebarBadge? badge;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    const radius = BorderRadius.all(Radius.circular(AppTokens.radiusSm));
    final box = Container(
      width: AppTokens.minTarget,
      height: height,
      alignment: Alignment.center,
      decoration: selected
          ? AppDecorations.sticker(
              colors,
              AppTone.accent,
              depth: AppTokens.shadowSm,
            )
          : BoxDecoration(
              color: hovered ? colors.wash : null,
              borderRadius: radius,
            ),
      foregroundDecoration: focused
          ? BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: colors.focus,
                width: AppTokens.focusWidth,
              ),
            )
          : null,
      child: Icon(
        icon,
        size: AppTokens.iconMd,
        color: selected ? colors.stickerInk : colors.ink,
      ),
    );
    final badge = this.badge;
    if (badge == null) return box;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        box,
        PositionedDirectional(
          top: -AppTokens.spaceXs - AppTokens.space2xs,
          end: -AppTokens.spaceSm,
          // Said in words as the item's value.
          child: ExcludeSemantics(
            child: AppCountSticker(count: badge.count, tone: badge.kind.tone),
          ),
        ),
      ],
    );
  }
}
