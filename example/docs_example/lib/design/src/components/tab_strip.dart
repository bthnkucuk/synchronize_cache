import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/chrome_scroll.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One tab of an [AppTabStrip]: what the tab shows. What it opens is the
/// app's business — the strip only reports [id]s.
@immutable
class AppTab {
  const new({
    required this.id,
    required this.label,
    this.icon,
    this.pinned = false,
    this.dirty = false,
    this.tooltip,
  });

  /// Unique among the strip's tabs; what the strip reports when the tab is
  /// selected or closed.
  final String id;

  /// A section's name, or the title of the item the tab holds.
  final String label;
  final IconData? icon;

  /// A fixed section: it cannot be closed, it comes first, and with an
  /// [icon] it is drawn as the icon alone, the [label] in its tooltip.
  final bool pinned;

  /// The tab holds changes that are not saved yet: a small orange mark
  /// after its label. Closing such a tab should ask first.
  final bool dirty;

  /// What hovering the tab says; the [label] when null.
  final String? tooltip;

  @override
  bool operator ==(Object other) =>
      other is AppTab &&
      other.id == id &&
      other.label == label &&
      other.icon == icon &&
      other.pinned == pinned &&
      other.dirty == dirty &&
      other.tooltip == tooltip;

  @override
  int get hashCode => Object.hash(id, label, icon, pinned, dirty, tooltip);

  @override
  String toString() =>
      'AppTab($id, $label${pinned ? ', pinned' : ''}${dirty ? ', dirty' : ''})';
}

/// Tabs like a browser's, for the demo's window: the fixed sections as
/// pinned tabs, then one closable tab per opened item.
///
/// Data in, events out: [tabs] and [activeId] say what to draw, [onSelect]
/// and [onClose] report what the reader did; the strip keeps no list of
/// its own. The active tab is a sheet of the page below, open at the
/// bottom — the body continues into it — the others sit on the strip's
/// wash. A closable tab shows its × on hover and on the active tab, and
/// always on a touch screen; a middle click closes it too. A [AppTab.dirty]
/// tab carries a small orange mark.
///
/// When the tabs do not fit the strip scrolls sideways — by drag, by the
/// mouse wheel, by the keyboard — with a fade at the side that has more,
/// and the active tab is scrolled into view whenever it changes. [actions]
/// — the "+" — sit at the end and never scroll.
///
/// The keyboard: the strip is one stop in the tab order (the active tab);
/// ←/→, Home and End move between the tabs, Enter or Space selects,
/// Delete closes. The shortcut the app binds to close the active tab is
/// shown in its × tooltip as [shortcutHint] ("⌘W"); the strip does not
/// bind it — the window's layout does.
class AppTabStrip extends StatefulWidget {
  const new({
    super.key,
    required this.tabs,
    required this.activeId,
    required this.onSelect,
    this.onClose,
    this.actions = const <Widget>[],
    this.shortcutHint,
    this.semanticLabel = 'Open tabs',
  });

  final List<AppTab> tabs;

  /// The tab on screen; none when null or not among [tabs].
  final String? activeId;

  /// A tab was picked: by a tap, or by Enter or Space.
  final ValueChanged<String> onSelect;

  /// A closable tab was closed: by its ×, a middle click, or Delete. Null:
  /// no tab shows a ×.
  final ValueChanged<String>? onClose;

  /// At the strip's end, outside the scrolling tabs: an `IconButton` with
  /// `LucideIcons.plus` and a tooltip.
  final List<Widget> actions;

  /// The keyboard shortcut that closes the active tab, e.g. "⌘W" or
  /// "Ctrl+W", added to its × tooltip.
  final String? shortcutHint;

  /// What a screen reader calls the strip.
  final String semanticLabel;

  @override
  State<AppTabStrip> createState() => _AppTabStripState();
}

/// Whether the platform is a touch screen's, where nothing hovers.
bool _touchPlatform(TargetPlatform platform) => switch (platform) {
  TargetPlatform.android ||
  TargetPlatform.iOS ||
  TargetPlatform.fuchsia => true,
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => false,
};

class _AppTabStripState extends State<AppTabStrip> {
  final ScrollController _scroll = ScrollController();
  final Map<String, FocusNode> _nodes = {};

  static const double _fadeWidth = ChromeScroll.fadeWidth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reveal(widget.activeId, animate: false),
    );
  }

  @override
  void didUpdateWidget(AppTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ids = {for (final tab in widget.tabs) tab.id};
    final gone = [
      for (final id in _nodes.keys)
        if (!ids.contains(id)) id,
    ];
    for (final id in gone) {
      final node = _nodes.remove(id)!;
      // Its tab leaves the tree in this frame; let go of it after.
      WidgetsBinding.instance.addPostFrameCallback((_) => node.dispose());
    }
    final oldIds = [for (final tab in oldWidget.tabs) tab.id];
    if (oldWidget.activeId != widget.activeId ||
        !listEquals(oldIds, [for (final tab in widget.tabs) tab.id])) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _reveal(widget.activeId),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  FocusNode _nodeFor(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'AppTab $id'));

  /// The tab that takes the keyboard when it comes to the strip: the
  /// active one, or the first.
  String? get _entryId {
    final tabs = widget.tabs;
    if (tabs.isEmpty) return null;
    return tabs.any((tab) => tab.id == widget.activeId)
        ? widget.activeId
        : tabs.first.id;
  }

  /// Scrolls the strip — and only the strip, not the page around it — as
  /// little as it takes to show the tab [id] whole and clear of the fades.
  void _reveal(String? id, {bool animate = true}) {
    if (!mounted || id == null || !_scroll.hasClients) return;
    final object = _nodes[id]?.context?.findRenderObject();
    if (object == null || !object.attached) return;
    final viewport = RenderAbstractViewport.maybeOf(object);
    if (viewport == null) return;
    final position = _scroll.position;
    final min = position.minScrollExtent;
    final max = position.maxScrollExtent;
    // The offsets that put the tab a fade's width in from the viewport's
    // end, and from its start.
    final atEnd = viewport.getOffsetToReveal(object, 1).offset + _fadeWidth;
    final atStart = viewport.getOffsetToReveal(object, 0).offset - _fadeWidth;
    var target = position.pixels;
    if (target < atEnd) target = atEnd;
    if (target > atStart) target = atStart;
    // Near an end, all the way: the first and the last tab show with the
    // strip's padding and no fade on their side.
    if (target - min <= _fadeWidth) target = min;
    if (max - target <= _fadeWidth) target = max;
    target = target.clamp(min, max);
    if ((target - position.pixels).abs() < 0.5) return;
    final duration = animate
        ? AppMotion.duration(context, AppMotion.base)
        : Duration.zero;
    if (duration == Duration.zero) {
      position.jumpTo(target);
    } else {
      position.animateTo(target, duration: duration, curve: AppMotion.move);
    }
  }

  void _focus(String id) {
    _nodes[id]?.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(id));
  }

  void _close(String id) {
    final onClose = widget.onClose;
    if (onClose == null) return;
    final tabs = widget.tabs;
    final index = tabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return;
    // The keyboard stays in the strip: it moves to a neighbour first.
    if (_nodes[id]?.hasFocus ?? false) {
      final neighbour = index + 1 < tabs.length
          ? tabs[index + 1]
          : index > 0
          ? tabs[index - 1]
          : null;
      if (neighbour != null) _nodes[neighbour.id]?.requestFocus();
    }
    onClose(id);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final tabs = widget.tabs;
    final index = tabs.indexWhere(
      (tab) => _nodes[tab.id]?.hasPrimaryFocus ?? false,
    );
    if (index < 0) return KeyEventResult.ignored;
    final forward = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    final key = event.logicalKey;
    int? target;
    if (key == LogicalKeyboardKey.arrowRight) {
      target = index + forward;
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      target = index - forward;
    } else if (key == LogicalKeyboardKey.home) {
      target = 0;
    } else if (key == LogicalKeyboardKey.end) {
      target = tabs.length - 1;
    } else if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      final tab = tabs[index];
      if (event is! KeyDownEvent || tab.pinned || widget.onClose == null) {
        return KeyEventResult.ignored;
      }
      _close(tab.id);
      return KeyEventResult.handled;
    }
    if (target == null) return KeyEventResult.ignored;
    _focus(tabs[target.clamp(0, tabs.length - 1)].id);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final touch = _touchPlatform(Theme.of(context).platform);
    final tabs = widget.tabs;
    final entryId = _entryId;

    final row = <Widget>[];
    for (final (index, tab) in tabs.indexed) {
      final active = tab.id == widget.activeId;
      if (index > 0) {
        final previousActive = tabs[index - 1].id == widget.activeId;
        row.add(_Separator(visible: !active && !previousActive));
      }
      final closable = !tab.pinned && widget.onClose != null;
      final hint = widget.shortcutHint;
      row.add(
        _TabView(
          key: ValueKey<String>('app-tab:${tab.id}'),
          tab: tab,
          active: active,
          focusNode: _nodeFor(tab.id)..skipTraversal = tab.id != entryId,
          touch: touch,
          onSelect: () => widget.onSelect(tab.id),
          onClose: closable ? () => _close(tab.id) : null,
          closeTooltip: active && hint != null
              ? 'Close tab ($hint)'
              : 'Close tab',
        ),
      );
    }

    Widget strip = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: row,
    );
    // A tab bar holds nothing but tabs, and at least one.
    if (tabs.isNotEmpty) {
      strip = Semantics(
        role: SemanticsRole.tabBar,
        label: widget.semanticLabel,
        container: true,
        explicitChildNodes: true,
        child: strip,
      );
    }

    final scrolling = ChromeScroll(
      controller: _scroll,
      color: colors.wash,
      fit: StackFit.expand,
      fadeBottom: AppTokens.borderWidth,
      fadeKey: 'app-tab-strip',
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: AppTokens.spaceSm,
      ),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: strip,
      ),
    );

    return SizedBox(
      height: AppTokens.tabStripHeight,
      child: ColoredBox(
        color: colors.wash,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // The top edge of the page below; the active tab covers it.
            PositionedDirectional(
              start: 0,
              end: 0,
              bottom: 0,
              height: AppTokens.borderWidth,
              child: ColoredBox(color: colors.ink),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: scrolling),
                if (widget.actions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: AppTokens.spaceXs,
                      end: AppTokens.spaceXs,
                      bottom: AppTokens.borderWidth,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: widget.actions,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One tab: a label on the strip, or — active — a sheet of the page below
/// with an ink outline on three sides.
class _TabView extends StatefulWidget {
  const new({
    super.key,
    required this.tab,
    required this.active,
    required this.focusNode,
    required this.touch,
    required this.onSelect,
    required this.onClose,
    required this.closeTooltip,
  });

  final AppTab tab;
  final bool active;
  final FocusNode focusNode;
  final bool touch;
  final VoidCallback onSelect;
  final VoidCallback? onClose;
  final String closeTooltip;

  @override
  State<_TabView> createState() => _TabViewState();
}

class _TabViewState extends State<_TabView> {
  bool _hovered = false;
  bool _focused = false;

  static const BorderRadius _radius = BorderRadius.vertical(
    top: Radius.circular(AppTokens.radiusSm),
  );

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final tab = widget.tab;
    final active = widget.active;
    final onClose = widget.onClose;
    final ink = active || _hovered ? colors.ink : colors.inkMuted;
    final iconOnly = tab.pinned && tab.icon != null;
    final showClose =
        onClose != null && (widget.touch || active || _hovered || _focused);

    final Widget face;
    if (iconOnly) {
      face = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            tab.icon,
            size: AppTokens.iconMd,
            color: ink,
            semanticLabel: tab.label,
          ),
          if (tab.dirty) ...[
            const SizedBox(width: AppTokens.spaceXs),
            const _DirtyMark(),
          ],
        ],
      );
    } else {
      face = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (tab.icon != null) ...[
            Icon(tab.icon, size: AppTokens.iconSm, color: ink),
            const SizedBox(width: AppTokens.spaceSm),
          ],
          Flexible(
            child: Text(
              tab.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(color: ink),
            ),
          ),
          if (tab.dirty) ...[const SizedBox(width: 6), const _DirtyMark()],
        ],
      );
    }

    // The outline is drawn over the tab, not around it: a tab keeps its
    // size whether it is active, focused or neither — selecting one moves
    // nothing — and the whole of it, the × included, is 44 tall to hit.
    // A decoration either way: a foreground decoration that comes and goes
    // builds the tab anew ([AppDecorations.focusRing]).
    final Decoration outline;
    if (_focused) {
      outline = BoxDecoration(
        borderRadius: _radius,
        border: Border.all(color: colors.focus, width: AppTokens.focusWidth),
      );
    } else if (active) {
      final side = BorderSide(color: colors.ink, width: AppTokens.borderWidth);
      outline = BoxDecoration(
        borderRadius: _radius,
        border: Border(top: side, left: side, right: side),
      );
    } else {
      outline = const BoxDecoration();
    }
    final inset = iconOnly ? AppTokens.spaceSm : AppTokens.spaceSmPlus;
    final box = Container(
      constraints: BoxConstraints(
        minWidth: AppTokens.minTarget,
        maxWidth: iconOnly ? double.infinity : AppTokens.tabMaxWidth,
        minHeight: AppTokens.minTarget,
        maxHeight: AppTokens.minTarget,
      ),
      padding: EdgeInsetsDirectional.only(
        start: inset,
        end: onClose == null ? inset : 0,
      ),
      decoration: BoxDecoration(
        color: active ? colors.paper : null,
        borderRadius: _radius,
      ),
      foregroundDecoration: outline,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: AppTooltip(
              message: tab.tooltip ?? tab.label,
              excludeFromSemantics: true,
              child: face,
            ),
          ),
          if (onClose != null)
            _CloseButton(
              visible: showClose,
              tooltip: widget.closeTooltip,
              semanticLabel: 'Close ${tab.label}',
              onPressed: onClose,
            ),
        ],
      ),
    );

    return Semantics(
      container: true,
      role: SemanticsRole.tab,
      selected: active,
      customSemanticsActions: onClose == null
          ? null
          : {const CustomSemanticsAction(label: 'Close tab'): onClose},
      child: Listener(
        onPointerDown: onClose == null
            ? null
            : (event) {
                if (event.kind == PointerDeviceKind.mouse &&
                    event.buttons == kMiddleMouseButton) {
                  onClose();
                }
              },
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            focusNode: widget.focusNode,
            onTap: widget.onSelect,
            onHover: (value) => setState(() => _hovered = value),
            onFocusChange: (value) => setState(() => _focused = value),
            customBorder: const RoundedRectangleBorder(borderRadius: _radius),
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (active) return null;
              if (states.contains(WidgetState.pressed)) {
                return colors.ink.withValues(alpha: 0.10);
              }
              if (states.contains(WidgetState.hovered)) {
                return colors.ink.withValues(alpha: 0.06);
              }
              return null;
            }),
            child: box,
          ),
        ),
      ),
    );
  }
}

/// A tab's ×: [AppTokens.minTarget] square to hit, a 24 px face that
/// darkens under the pointer. Hidden, it keeps its room — hovering a tab
/// moves nothing — and lets taps through to the tab.
///
/// Shown, it is a button of its own to a screen reader — "Close Todo 42" —
/// inside the tab's node: on the web the accessibility tree is what a
/// click lands on, and a × that was part of the tab's node selected the
/// tab instead of closing it (QA 2026-09-28 F24). The tab keeps its
/// "Close tab" action as well.
class _CloseButton extends StatefulWidget {
  const new({
    required this.visible,
    required this.tooltip,
    required this.semanticLabel,
    required this.onPressed,
  });

  final bool visible;
  final String tooltip;
  final String semanticLabel;
  final VoidCallback onPressed;

  @override
  State<_CloseButton> createState() => _CloseButtonState();
}

class _CloseButtonState extends State<_CloseButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    const radius = BorderRadius.all(Radius.circular(AppTokens.radiusSm));
    final wash = _pressed
        ? colors.ink.withValues(alpha: 0.16)
        : _hovered
        ? colors.ink.withValues(alpha: 0.10)
        : null;
    return Semantics(
      container: widget.visible,
      button: widget.visible,
      label: widget.visible ? widget.semanticLabel : null,
      onTap: widget.visible ? widget.onPressed : null,
      excludeSemantics: true,
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: Opacity(
          opacity: widget.visible ? 1 : 0,
          child: AppTooltip(
            message: widget.tooltip,
            excludeFromSemantics: true,
            child: InkWell(
              onTap: widget.onPressed,
              canRequestFocus: false,
              onHover: (value) => setState(() => _hovered = value),
              onHighlightChanged: (value) => setState(() => _pressed = value),
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              child: SizedBox.square(
                dimension: AppTokens.minTarget,
                child: Center(
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: wash,
                      borderRadius: radius,
                    ),
                    child: Icon(
                      LucideIcons.x,
                      size: AppTokens.iconSm,
                      color: colors.ink,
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

/// The mark of a tab with unsaved changes: a small orange sticker.
class _DirtyMark extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      label: 'unsaved changes',
      child: Container(
        key: const ValueKey<String>('app-tab-dirty'),
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: colors.fill(AppTone.caution),
          borderRadius: const BorderRadius.all(Radius.circular(2)),
          border: Border.all(color: colors.stickerInk, width: 1.5),
        ),
      ),
    );
  }
}

/// The hairline between two tabs on the strip; none next to the active
/// one. Always there, so a tab that becomes active moves nothing.
class _Separator extends StatelessWidget {
  const new({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: AppTokens.hairline,
    height: AppTokens.minTarget,
    child: Center(
      child: SizedBox(
        width: AppTokens.hairline,
        height: 20,
        child: ColoredBox(
          color: visible ? AppColors.of(context).rule : Colors.transparent,
        ),
      ),
    ),
  );
}
