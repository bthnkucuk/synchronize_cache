import 'dart:async';
import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/chrome_scroll.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One window of an [AppWindowRow]: its [id], what the switcher calls it
/// ([label]), and the window itself ([child], an `AppWindow`).
@immutable
class AppWindowRowItem {
  const new({
    required this.id,
    required this.label,
    required this.child,
    this.icon = LucideIcons.smartphone,
    this.attention,
  });

  /// Unique in the row; what the row reports when the window is focused.
  final String id;

  /// What the switcher calls the window: "Device B".
  final String label;
  final IconData icon;
  final Widget child;

  /// What waits for the reader in the window — "Needs you" — which the
  /// switcher marks; `null`: nothing.
  final String? attention;
}

/// Several `AppWindow`s side by side on one page — the demo's devices, one
/// window each, so the sync between them can be watched.
///
/// - **How many show** is the row's own width: three from
///   [AppTokens.expandedBreakpoint], two from [AppTokens.compactBreakpoint],
///   one below ([capacityFor]). The ones shown are [focusedId] and the most
///   recently focused others ([recentIds]), in the order of [items]
///   ([shownIds]); equal widths, [AppTokens.mastheadGap] from one outline
///   to the next. When not every window shows, an [AppWindowSwitcher] over
///   the row lists them all.
/// - **The others stay mounted**, out of sight: not painted, not hit, not
///   read by a screen reader, their tickers stopped and their layout the
///   one they had when they were last shown — a window keeps its tabs, its
///   scroll positions and what was typed in it.
/// - **One window alone** is laid out exactly as an `AppWindow` on the
///   page; a [maximizedId] window fills the row alone.
/// - **Focus follows the reader**: a pointer down anywhere in a window, or
///   the keyboard moving into it (Tab, Shift+Tab, an arrow key), reports it
///   through [onFocus] — before the tap it starts does anything. Focus a
///   window takes by itself — an autofocus, a page its navigator pushes —
///   reports nothing: a window in the background never takes the reader
///   away. The focused window stands out: its hard shadow is the deep one,
///   the others lie lower.
///
/// A window in a row takes its margin from the row ([windowMarginOf]): the
/// row keeps the page around the windows, each window its shadow's room.
///
/// **A window that goes leaves nothing under a still pointer.** When a
/// window closes, the others move — the next one's × can land where the
/// closed one's was, right under the mouse. Until the pointer moves (a few
/// pixels), the spot it stands on is nobody's: no hover, so no tooltip over
/// the window that slid in, and no click, so the second click of a double
/// click does not close it too (QA round 3, N23). Anywhere else the row
/// answers as ever — a tap elsewhere, a touch, the keyboard.
class AppWindowRow extends StatefulWidget {
  const new({
    super.key,
    required this.items,
    required this.focusedId,
    this.recentIds = const [],
    this.maximizedId,
    this.onFocus,
    this.onNew,
    this.newLabel = 'New device',
    this.newTooltip,
    this.switcherLabel = 'Devices on this page',
  });

  final List<AppWindowRowItem> items;

  /// The window the reader is in.
  final String focusedId;

  /// The windows' ids, the most recently focused first: which others show
  /// when not every one fits.
  final List<String> recentIds;

  /// The window that fills the row alone; `null` when none does.
  final String? maximizedId;

  /// A window was touched, or the keyboard went into it; a device of the
  /// switcher was picked.
  final ValueChanged<String>? onFocus;

  /// The switcher's "New device"; `null` hides it (the row is full).
  final VoidCallback? onNew;
  final String newLabel;
  final String? newTooltip;

  /// What a screen reader calls the switcher.
  final String switcherLabel;

  /// How far the pointer moves before its spot is the row's again.
  static const _moveSlop = 4.0;

  /// How long, after a window went, the windows' buttons take no tap: a
  /// double click's second click (a system's double-click interval).
  static const closeSettle = Duration(milliseconds: 500);

  /// How many windows a row [width] wide shows side by side.
  static int capacityFor(double width) {
    if (width >= AppTokens.expandedBreakpoint) return 3;
    if (width >= AppTokens.compactBreakpoint) return 2;
    return 1;
  }

  /// The windows a row shows — [focusedId], then the most recently focused
  /// others up to [capacity] — in the order of [ids]; [maximizedId] alone
  /// when there is one.
  static List<String> shownIds({
    required List<String> ids,
    required String focusedId,
    required List<String> recentIds,
    required int capacity,
    String? maximizedId,
  }) {
    if (maximizedId != null && ids.contains(maximizedId)) return [maximizedId];
    final picked = <String>{if (ids.contains(focusedId)) focusedId};
    for (final id in [...recentIds, ...ids]) {
      if (picked.length >= capacity) break;
      if (ids.contains(id)) picked.add(id);
    }
    return [
      for (final id in ids)
        if (picked.contains(id)) id,
    ];
  }

  /// The margin a window inside a row keeps around its frame — the room of
  /// its hard shadow — or `null` outside a row, or alone in one: then the
  /// window keeps the page's own margin.
  static EdgeInsets? windowMarginOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppWindowRowScope>()?.margin;

  /// Whether the window around [context] is the row's focused one; true
  /// outside a row.
  static bool isFocused(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_AppWindowRowScope>()
          ?.focused ??
      true;

  /// Whether a window of the row went a moment ago ([closeSettle]): the
  /// windows' own buttons — close, maximize, new — take no tap meanwhile.
  /// With the accessibility tree on, the browser turns a click into the
  /// button's tap, which no hit test sees: the still-pointer guard never
  /// met it, and a double click on a × closed two windows, or left the demo
  /// with the last one (QA round 4, N23).
  static bool isSettling(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_AppWindowRowScope>()
          ?.settling ??
      false;

  @override
  State<AppWindowRow> createState() => _AppWindowRowState();
}

class _AppWindowRowState extends State<AppWindowRow> {
  /// Where each window was last shown: a hidden window keeps it, so it is
  /// not laid out again for a place nobody sees.
  final Map<String, Rect> _lastShown = {};

  /// Where a mouse was last seen over the row.
  Offset? _pointer;

  /// Where the pointer stood when a window went, while it has not moved
  /// since: what slid under it is not the pointer's yet.
  Offset? _stillAt;

  /// Whether a window went less than [AppWindowRow.closeSettle] ago.
  bool _settling = false;
  Timer? _settle;

  @override
  void didUpdateWidget(AppWindowRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final gone = oldWidget.items.any(
      (old) => widget.items.every((item) => item.id != old.id),
    );
    if (!gone) return;
    if (_pointer != null) _stillAt = _pointer;
    _settling = true;
    _settle?.cancel();
    _settle = Timer(AppWindowRow.closeSettle, () {
      if (mounted) setState(() => _settling = false);
    });
  }

  @override
  void dispose() {
    _settle?.cancel();
    super.dispose();
  }

  void _moved(PointerEvent event) {
    _pointer = event.position;
    final still = _stillAt;
    if (still != null &&
        (event.position - still).distance > AppWindowRow._moveSlop) {
      setState(() => _stillAt = null);
    }
  }

  static EdgeInsets _pageMargin(double width) =>
      switch (AppWindowSize.fromWidth(width)) {
        AppWindowSize.compact => const EdgeInsets.all(AppTokens.spaceSm),
        AppWindowSize.medium => const EdgeInsets.all(AppTokens.spaceMd),
        AppWindowSize.expanded => const EdgeInsets.all(AppTokens.spaceLg),
      };

  /// The rectangles of the [shown] windows in an area of [size]: one fills
  /// it; several share it, the page's margin around them and the gap
  /// between their outlines.
  static Map<String, Rect> _rects(Size size, List<String> shown) {
    if (shown.length < 2) {
      return {for (final id in shown) id: Offset.zero & size};
    }
    final margin = _pageMargin(size.width);
    const shadow = AppTokens.shadowLg;
    // Each window keeps its shadow's room to the right and below: the row
    // keeps the rest of the margin, and the gap is what is left of the
    // masthead's between one outline and the next.
    final left = margin.left;
    final top = margin.top;
    final right = math.max(0.0, margin.right - shadow);
    final bottom = math.max(0.0, margin.bottom - shadow);
    const gap = AppTokens.mastheadGap - shadow;
    final width = math.max(
      0.0,
      (size.width - left - right - gap * (shown.length - 1)) / shown.length,
    );
    final height = math.max(0.0, size.height - top - bottom);
    return {
      for (final (index, id) in shown.indexed)
        id: Rect.fromLTWH(left + index * (width + gap), top, width, height),
    };
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final ids = [for (final item in widget.items) item.id];
      final shown = AppWindowRow.shownIds(
        ids: ids,
        focusedId: widget.focusedId,
        recentIds: widget.recentIds,
        capacity: AppWindowRow.capacityFor(constraints.maxWidth),
        maximizedId: widget.maximizedId,
      );
      final switcher = shown.length < ids.length && widget.maximizedId == null;
      final windows = Expanded(
        child: LayoutBuilder(
          builder: (context, area) {
            final rects = _rects(area.biggest, shown);
            _lastShown.addAll(rects);
            _lastShown.removeWhere((id, _) => !ids.contains(id));
            final fallback =
                rects.values.firstOrNull ?? Offset.zero & area.biggest;
            final several = rects.length > 1;
            return Listener(
              behavior: HitTestBehavior.translucent,
              onPointerHover: _moved,
              onPointerMove: _moved,
              // A press elsewhere — a touch has no hover — ends it too.
              onPointerDown: _moved,
              child: _StillPointerGuard(
                at: _stillAt,
                slop: AppWindowRow._moveSlop,
                child: Stack(
                  children: [
                    for (final item in widget.items)
                      _placed(
                        item,
                        rect: _lastShown[item.id] ?? fallback,
                        shown: rects.containsKey(item.id),
                        several: several,
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      );
      if (!switcher) return Column(children: [windows]);
      final margin = _pageMargin(constraints.maxWidth);
      return Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              margin.left,
              margin.top,
              margin.right,
              0,
            ),
            child: AppWindowSwitcher(
              items: [
                for (final item in widget.items)
                  AppWindowSwitcherItem(
                    id: item.id,
                    label: item.label,
                    icon: item.icon,
                    attention: item.attention,
                  ),
              ],
              selectedId: widget.focusedId,
              shownIds: shown.toSet(),
              onSelected: (id) => widget.onFocus?.call(id),
              onNew: widget.onNew,
              newLabel: widget.newLabel,
              newTooltip: widget.newTooltip,
              semanticLabel: widget.switcherLabel,
            ),
          ),
          windows,
        ],
      );
    },
  );

  Widget _placed(
    AppWindowRowItem item, {
    required Rect rect,
    required bool shown,
    required bool several,
  }) {
    final focused = item.id == widget.focusedId;
    return Positioned.fromRect(
      key: ValueKey<String>('app-window-row:${item.id}'),
      rect: rect,
      // A semantics container per window: a window's navigator lays its
      // page over a modal barrier, which hides from a screen reader what
      // was painted before it in the same container — the switcher over
      // the row, the windows beside it.
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: Offstage(
          offstage: !shown,
          child: TickerMode(
            enabled: shown,
            child: ExcludeFocus(
              excluding: !shown,
              child: _AppWindowRowScope(
                margin: several
                    ? const EdgeInsets.only(
                        right: AppTokens.shadowLg,
                        bottom: AppTokens.shadowLg,
                      )
                    : null,
                focused: focused || !several,
                settling: _settling,
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (inside) {
                    if (inside && !focused && _travelling()) {
                      widget.onFocus?.call(item.id);
                    }
                  },
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) {
                      if (!focused) widget.onFocus?.call(item.id);
                    },
                    child: item.child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Makes the spot [at] — a global position — nobody's: nothing under it is
/// hit, neither by the pointer's hover nor by a click; everywhere else the
/// child is hit as ever. `null`: nothing is set aside.
class _StillPointerGuard extends SingleChildRenderObjectWidget {
  const new({required this.at, required this.slop, super.child});

  final Offset? at;
  final double slop;

  @override
  _RenderStillPointerGuard createRenderObject(BuildContext context) =>
      _RenderStillPointerGuard(at, slop);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderStillPointerGuard renderObject,
  ) {
    renderObject
      ..at = at
      ..slop = slop;
  }
}

class _RenderStillPointerGuard extends RenderProxyBox {
  new(this.at, this.slop);

  Offset? at;
  double slop;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final at = this.at;
    if (at != null && (localToGlobal(position) - at).distance <= slop) {
      return false;
    }
    return super.hitTest(result, position: position);
  }
}

/// Whether the keyboard is moving the focus right now — Tab, Shift+Tab or
/// an arrow key held down — rather than a widget taking it by itself.
bool _travelling() {
  final pressed = HardwareKeyboard.instance.logicalKeysPressed;
  return _travelKeys.any(pressed.contains);
}

final _travelKeys = [
  LogicalKeyboardKey.tab,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
];

class _AppWindowRowScope extends InheritedWidget {
  const new({
    required this.margin,
    required this.focused,
    required this.settling,
    required super.child,
  });

  final EdgeInsets? margin;
  final bool focused;
  final bool settling;

  @override
  bool updateShouldNotify(_AppWindowRowScope oldWidget) =>
      oldWidget.margin != margin ||
      oldWidget.focused != focused ||
      oldWidget.settling != settling;
}

/// One device of an [AppWindowSwitcher].
@immutable
class AppWindowSwitcherItem {
  const new({
    required this.id,
    required this.label,
    this.icon = LucideIcons.smartphone,
    this.attention,
  });

  final String id;

  /// "Device B".
  final String label;
  final IconData icon;

  /// What waits for the reader in that window — "Needs you": a small
  /// conflict sticker after the name, and said to a screen reader.
  final String? attention;
}

/// The windows of an [AppWindowRow] that are not all on screen — a phone
/// shows one, a tablet two — as a strip of devices over the row: the one
/// the reader is in on the yellow sticker, the others on screen on the
/// sheet, the ones out of sight on the wash; a tap brings a window on
/// screen and puts the reader in it. "New device" at the end, which never
/// scrolls.
///
/// Every device is hit [AppTokens.minTarget] tall; to a screen reader it
/// is a button that says whether it is on screen and selected.
class AppWindowSwitcher extends StatelessWidget {
  const new({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.shownIds = const {},
    this.onNew,
    this.newLabel = 'New device',
    this.newTooltip,
    this.semanticLabel = 'Devices on this page',
  });

  final List<AppWindowSwitcherItem> items;

  /// The device the reader is in.
  final String selectedId;

  /// The devices whose windows are on screen besides the selected one.
  final Set<String> shownIds;
  final ValueChanged<String> onSelected;

  /// "New device"; `null` hides it.
  final VoidCallback? onNew;
  final String newLabel;
  final String? newTooltip;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final onNew = this.onNew;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: semanticLabel,
      child: SizedBox(
        height: AppTokens.minTarget,
        child: Row(
          children: [
            Expanded(
              child: ChromeScroll(
                color: colors.paper,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (index, item) in items.indexed) ...[
                      if (index > 0)
                        const SizedBox(
                          width: AppTokens.mastheadGap - AppTokens.shadowSm,
                        ),
                      _SwitcherDevice(
                        item: item,
                        selected: item.id == selectedId,
                        shown:
                            item.id == selectedId || shownIds.contains(item.id),
                        onTap: () => onSelected(item.id),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (onNew != null) ...[
              const SizedBox(width: AppTokens.spaceSm),
              AppTooltip(
                message: newTooltip ?? newLabel,
                excludeFromSemantics: true,
                child: OutlinedButton.icon(
                  onPressed: onNew,
                  icon: const Icon(LucideIcons.plus),
                  label: Text(newLabel),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A device of the switcher: a small raised sheet with the device's icon
/// and name — the yellow sticker when it is the one the reader is in, the
/// wash when its window is out of sight.
class _SwitcherDevice extends StatefulWidget {
  const new({
    required this.item,
    required this.selected,
    required this.shown,
    required this.onTap,
  });

  final AppWindowSwitcherItem item;
  final bool selected;
  final bool shown;
  final VoidCallback onTap;

  @override
  State<_SwitcherDevice> createState() => _SwitcherDeviceState();
}

class _SwitcherDeviceState extends State<_SwitcherDevice> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final selected = widget.selected;
    final fill = selected
        ? colors.fill(AppTone.accent)
        : widget.shown || _hovered
        ? colors.sheet
        : colors.wash;
    final ink = selected
        ? colors.stickerInk
        : widget.shown
        ? colors.ink
        : colors.inkMuted;
    final pressed = _pressed && !selected;
    final where = selected
        ? 'the one you are in'
        : widget.shown
        ? 'on screen'
        : 'out of sight';
    final attention = widget.item.attention;
    // One node, a button: its words, and the ink well's tap and focus merged
    // into it — an element the browser's focus follows onto the device (QA
    // round 6's tree check: excluded with what it draws, the focus left a
    // Tab stop of Flutter's no element stood for). What it draws is not
    // read.
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        label: [widget.item.label, where, ?attention?.toLowerCase()].join(', '),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (value) => setState(() => _hovered = value),
            onFocusChange: (value) => setState(() => _focused = value),
            onHighlightChanged: (value) => setState(() => _pressed = value),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            customBorder: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(
                Radius.circular(AppTokens.radiusSm),
              ),
            ),
            child: ExcludeSemantics(
              child: SizedBox(
                height: AppTokens.minTarget,
                child: Center(
                  widthFactor: 1,
                  child: Transform.translate(
                    offset: pressed
                        ? const Offset(AppTokens.shadowSm, AppTokens.shadowSm)
                        : Offset.zero,
                    child: Container(
                      height:
                          AppTokens.mastheadActionHeight - AppTokens.spaceXs,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppTokens.spaceSmPlus,
                      ),
                      decoration: AppDecorations.raised(
                        colors,
                        fill: fill,
                        outline: ink,
                        radius: AppTokens.radiusSm,
                        depth: pressed ? 0 : AppTokens.shadowSm,
                      ),
                      foregroundDecoration: AppDecorations.focusRing(
                        colors,
                        focused: _focused,
                        radius: const BorderRadius.all(
                          Radius.circular(AppTokens.radiusSm),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.item.icon,
                            size: AppTokens.iconSm,
                            color: ink,
                          ),
                          const SizedBox(width: AppTokens.spaceXs),
                          Text(
                            widget.item.label,
                            maxLines: 1,
                            softWrap: false,
                            style: AppTypography.of(context).chip
                                .copyWith(color: ink),
                          ),
                          if (attention != null) ...[
                            const SizedBox(width: AppTokens.spaceXs),
                            AppTooltip(
                              message: attention,
                              excludeFromSemantics: true,
                              child: Container(
                                key: const ValueKey<String>(
                                  'app-window-attention',
                                ),
                                padding: const EdgeInsets.all(2),
                                decoration: AppDecorations.sticker(
                                  colors,
                                  AppTone.conflict,
                                ),
                                child: Icon(
                                  LucideIcons.gitMerge,
                                  size: 12,
                                  color: colors.stickerInk,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
