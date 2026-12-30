import 'dart:math' as math;

import 'package:base_menu/base_menu.dart';
import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/list_row.dart';
import 'package:docs_example/design/src/focus_return.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// One entry of an [AppMenu]: an item ([AppMenuItem]), a rule
/// ([AppMenuDivider]) or a group's name ([AppMenuHeading]).
@immutable
sealed class AppMenuEntry {
  const new();
}

/// An action of an [AppMenu]: its icon, its label and what it does. A
/// [selected] item carries a check — the one you are in; a [destructive]
/// one is said in the negative ink — a device closed; [hint] is a short
/// note at its end. Without [onSelected] it is shown, disabled.
final class AppMenuItem extends AppMenuEntry {
  const new({
    required this.label,
    this.icon,
    this.onSelected,
    this.selected = false,
    this.destructive = false,
    this.hint,
  });

  final String label;
  final IconData? icon;

  /// What picking it does — after the menu has closed.
  final VoidCallback? onSelected;
  final bool selected;
  final bool destructive;
  final String? hint;
}

/// A hairline between two groups of items.
final class AppMenuDivider extends AppMenuEntry {
  const new();
}

/// A group's name over its items, as an eyebrow.
final class AppMenuHeading extends AppMenuEntry {
  const new(this.label);

  final String label;
}

/// Where an [AppMenu] opens next to what it is the menu of.
enum AppMenuPlacement {
  /// At its end, top edges aligned: a rail's item.
  end,

  /// Under it, end edges aligned: a pill in a bar.
  below,
}

/// Opens and closes an [AppMenu] from code: a button that opens it, a
/// shortcut, a trigger somewhere else than the menu's child.
class AppMenuController {
  _AppMenuState? _state;

  /// Whether the anchored menu is open.
  bool get isOpen => _state?._menu.isOpen ?? false;

  /// Opens the menu — anchored on a wide screen, on its first item, or its
  /// sheet on a phone ([AppMenu.showsSheet]). [at] is the global rectangle
  /// it opens next to, when that is not the menu's child: a rail's item.
  /// Closing it gives the focus back to [returnFocus], or to what had it.
  void open({Rect? at, FocusNode? returnFocus}) =>
      _state?._open(at: at, returnFocus: returnFocus);

  /// Closes the anchored menu.
  void close() => _state?._menu.close();
}

/// A menu of actions for [child] — the design's adaptive rule: on a tablet
/// or a desktop an anchored menu next to [child]; on a phone the same
/// entries as a sheet route, which the app opens ([onSheet]; every sheet is
/// a route, and the design system routes nothing).
///
/// It opens with a right-click or a long-press on [child] ([secondary]),
/// the keyboard's menu key or Shift+F10 while the focus is in [child], or
/// from [controller]. [entries] are built each time it opens: what they
/// say is true then.
///
/// The menu is a sheet with the ink outline and the deep hard shadow; its
/// items are dense rows — icon, label, a check or a hint — the wash under
/// the pointer, the focus ring under the keyboard. It opens on its first
/// item however it opens — a key, a click, a right-click, a screen reader's
/// activation — as the WAI-ARIA menu button does. ↑ and ↓ move, Home and
/// End jump, Enter or Space picks, Esc and a tap outside close; closing
/// gives the focus back to the trigger. A screen reader hears a menu of
/// menu items (base_menu: the WAI-ARIA menu pattern).
class AppMenu extends StatefulWidget {
  const new({
    super.key,
    required this.entries,
    this.child,
    this.builder,
    this.onSheet,
    this.controller,
    this.secondary = true,
    this.placement = AppMenuPlacement.below,
    this.semanticLabel,
  }) : assert(
         (child == null) != (builder == null),
         'An AppMenu has a child, or a builder of its trigger.',
       );

  /// The menu's entries, built when it opens.
  final List<AppMenuEntry> Function() entries;

  /// What the menu is for: a rail's item, a card.
  final Widget? child;

  /// Builds a trigger that opens the menu on a tap — the tab strip's "+",
  /// the user pill — with the way to open it (a second tap closes it); ↓
  /// on it opens it too. Closed, the menu gives the focus back to the
  /// trigger's own focus node, however it was pressed.
  final Widget Function(BuildContext context, VoidCallback toggle)? builder;

  /// Opens the same entries as a sheet route, on a phone. Without it the
  /// anchored menu opens everywhere.
  final VoidCallback? onSheet;
  final AppMenuController? controller;

  /// Whether a right-click, a long-press or the menu key on [child] opens
  /// it.
  final bool secondary;
  final AppMenuPlacement placement;

  /// What a screen reader calls the menu.
  final String? semanticLabel;

  /// Whether [context] opens a menu as its sheet: on a phone's width.
  static bool showsSheet(BuildContext context) =>
      AppWindowSize.of(context) == AppWindowSize.compact;

  /// Whether [event] asks for the menu of what has the focus: the
  /// keyboard's menu key, or Shift+F10.
  static bool isMenuKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey == LogicalKeyboardKey.contextMenu) return true;
    return event.logicalKey == LogicalKeyboardKey.f10 &&
        HardwareKeyboard.instance.isShiftPressed;
  }

  /// The key of an opened menu's surface, for a test to find it.
  static const surfaceKey = ValueKey<String>('app-menu-surface');

  @override
  State<AppMenu> createState() => _AppMenuState();
}

class _AppMenuState extends State<AppMenu> {
  final _menu = MenuController();

  /// Around the surface, never focused itself: whether the focus is in the
  /// menu when it closes.
  final _surfaceFocus = FocusNode(
    debugLabel: 'AppMenu surface',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Around the trigger [AppMenu.builder] builds, never focused itself:
  /// where the trigger's own focus node is found ([_builtTrigger]).
  final _triggerScope = FocusNode(
    debugLabel: 'AppMenu trigger',
    canRequestFocus: false,
    skipTraversal: true,
  );
  late AppMenuController _controller;
  BuildContext? _anchorContext;
  FocusNode? _returnFocus;

  @override
  void initState() {
    super.initState();
    _controller = (widget.controller ?? AppMenuController()).._state = this;
    _surfaceFocus.addListener(_surfaceFocused);
  }

  /// Whether this opening kept the focus the menu took ([_surfaceFocused]).
  var _kept = false;

  /// The menu took the keyboard's focus — its first item, as it opened:
  /// it keeps it through what a browser says next. The page's elements move
  /// as the menu comes, the trigger's with them; a browser that tells of it
  /// a turn later took the focus from the item, and no key reached the
  /// menu (QA round 5, N35).
  void _surfaceFocused() {
    if (_kept || !_menu.isOpen || !_surfaceFocus.hasFocus) return;
    final item = FocusManager.instance.primaryFocus;
    if (item == null) return;
    _kept = true;
    appKeepFocus(item);
  }

  @override
  void didUpdateWidget(AppMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    if (identical(_controller._state, this)) _controller._state = null;
    _controller = (widget.controller ?? AppMenuController()).._state = this;
  }

  @override
  void dispose() {
    if (identical(_controller._state, this)) _controller._state = null;
    HardwareKeyboard.instance.removeHandler(_escape);
    _surfaceFocus
      ..removeListener(_surfaceFocused)
      ..dispose();
    _triggerScope.dispose();
    super.dispose();
  }

  /// While the menu is open, Esc closes it wherever the keyboard's focus is
  /// — also when a pointer opened it, and the focus stayed on the page.
  void _opened() {
    _kept = false;
    HardwareKeyboard.instance.addHandler(_escape);
  }

  bool _escape(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape ||
        !_menu.isOpen) {
      return false;
    }
    _menu.close();
    return true;
  }

  void _open({Rect? at, FocusNode? returnFocus}) {
    if (!mounted) return;
    if (widget.onSheet case final onSheet? when AppMenu.showsSheet(context)) {
      onSheet();
      return;
    }
    _returnFocus = returnFocus ?? FocusManager.instance.primaryFocus;
    final anchor = _anchorContext?.findRenderObject();
    Offset? position;
    if (at != null && anchor is RenderBox && anchor.hasSize) {
      final local = anchor.globalToLocal(at.topLeft) & at.size;
      position =
          switch (widget.placement) {
            AppMenuPlacement.end => local.topRight,
            AppMenuPlacement.below => local.bottomRight,
          } +
          _offset;
    }
    _menu.open(position: position);
    // On its first item, however it opened. With the accessibility tree on,
    // the page's elements move as the menu comes (Flutter's menus show
    // through an `OverlayPortal`): the trigger's element is blurred, and a
    // menu that left the focus on the trigger changed nothing the engine
    // would focus again — the browser's focus was the body while the menu
    // was open, and after Esc (QA round 6, N40: a click, a right-click, a
    // screen reader's activation). Taken into the menu, the focus is on an
    // element the engine focuses, and the way back is a key's.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final anchorContext = _anchorContext;
      if (!mounted || !_menu.isOpen || anchorContext == null) return;
      Actions.maybeInvoke(anchorContext, const EnterMenuIntent.focusFirst());
    });
  }

  /// A tap on the trigger [AppMenu.builder] built: opens the menu or closes
  /// it. Closed, it gives the focus back to the trigger — also after a
  /// screen reader's activation, which leaves the focus where it was.
  void _toggle() {
    if (_menu.isOpen) {
      _menu.close();
      return;
    }
    _open(returnFocus: _builtTrigger ?? FocusManager.instance.primaryFocus);
  }

  /// The trigger's own focus node: the first one under [_triggerScope] that
  /// the keyboard reaches.
  FocusNode? get _builtTrigger {
    for (final node in _triggerScope.descendants) {
      if (node.canRequestFocus && !node.skipTraversal) return node;
    }
    return null;
  }

  /// The menu closed: the focus goes back where it was when it opened —
  /// when it was in the menu, or nowhere; a click on something else keeps
  /// it there.
  void _closed() {
    HardwareKeyboard.instance.removeHandler(_escape);
    final back = _returnFocus;
    _returnFocus = null;
    if (back == null) return;
    final inMenu = _surfaceFocus.hasFocus;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final now = FocusManager.instance.primaryFocus;
      final lost = now == null || now == FocusManager.instance.rootScope;
      if ((inMenu || lost) && back.context != null && back.canRequestFocus) {
        back.requestFocus();
      }
    });
    // And again if the browser says, as the menu's elements go, that the
    // element with its focus went: a route's return does the same.
    if (inMenu) appKeepFocus(back);
  }

  AlignmentGeometry get _anchorAttachment => switch (widget.placement) {
    AppMenuPlacement.end => AlignmentDirectional.topEnd,
    AppMenuPlacement.below => AlignmentDirectional.bottomEnd,
  };

  AlignmentGeometry get _menuAttachment => switch (widget.placement) {
    AppMenuPlacement.end => AlignmentDirectional.topStart,
    AppMenuPlacement.below => AlignmentDirectional.topEnd,
  };

  /// The gap between the trigger and the menu — past a rail's ink rule.
  Offset get _offset => switch (widget.placement) {
    AppMenuPlacement.end => const Offset(
      AppTokens.spaceXs + AppTokens.borderWidth,
      0,
    ),
    AppMenuPlacement.below => const Offset(0, AppTokens.spaceXs),
  };

  @override
  Widget build(BuildContext context) {
    Widget trigger(BuildContext anchorContext, Widget? child) {
      _anchorContext = anchorContext;
      final content = child ?? const SizedBox.shrink();
      if (!widget.secondary) return content;
      return Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (node, event) {
          if (!AppMenu.isMenuKey(event)) return KeyEventResult.ignored;
          _open(
            at: FocusManager.instance.primaryFocus?.rect,
            returnFocus: FocusManager.instance.primaryFocus,
          );
          return KeyEventResult.handled;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          // Its secondary tap would be a tap action that does nothing: a
          // nameless button around the child (QA round 6, N42's).
          excludeFromSemantics: true,
          // A trigger the menu builds gets the focus back as after a tap.
          onSecondaryTapUp: (_) => _open(returnFocus: _builtTrigger),
          onLongPress: () => _open(returnFocus: _builtTrigger),
          // A child's menu is its long-press, on the child's own node. A
          // trigger the menu builds opens it on a tap, and says so itself:
          // a long-press action beside its tap would only make a screen
          // reader's node of it a node of its row.
          child: widget.builder != null
              ? content
              : Semantics(onLongPress: _open, child: content),
        ),
      );
    }

    return BaseMenu(
      controller: _menu,
      onOpen: _opened,
      onClose: _closed,
      semanticProperties: SemanticsProperties(
        scopesRoute: true,
        role: SemanticsRole.menu,
        label: widget.semanticLabel,
      ),
      positionDelegate: DefaultMenuPositioningDelegate(
        anchorAttachment: _anchorAttachment,
        menuAttachment: _menuAttachment,
        offset: _offset,
      ),
      menu: Focus(
        focusNode: _surfaceFocus,
        includeSemantics: false,
        child: Builder(
          builder: (context) => _AppMenuSurface(entries: widget.entries()),
        ),
      ),
      builder: (anchorContext, _, child) => trigger(anchorContext, child),
      child:
          widget.child ??
          Focus(
            focusNode: _triggerScope,
            includeSemantics: false,
            child: Builder(
              builder: (context) => widget.builder!(context, _toggle),
            ),
          ),
    );
  }
}

/// The menu's surface: a sheet with the ink outline and the deep hard
/// shadow, its entries in a column.
class _AppMenuSurface extends StatelessWidget {
  const new({required this.entries});

  final List<AppMenuEntry> entries;

  static const double _minWidth = 220;
  static const double _maxWidth = 320;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final maxWidth = math.max(_maxWidth, textScaler.scale(_maxWidth));
    return Material(
      key: AppMenu.surfaceKey,
      type: MaterialType.transparency,
      child: DecoratedBox(
        decoration: AppDecorations.raised(
          colors,
          fill: colors.sheet,
          radius: AppTokens.radiusMd,
          depth: AppTokens.shadowLg,
        ),
        child: Padding(
          padding: const EdgeInsets.all(
            AppTokens.borderWidth + AppTokens.spaceXs,
          ),
          child: BaseMenuPanel(
            constraints: BoxConstraints(
              minWidth: _minWidth,
              maxWidth: maxWidth,
            ),
            children: [
              for (final entry in entries)
                switch (entry) {
                  AppMenuItem() => _AppMenuItemRow(item: entry),
                  AppMenuDivider() => Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppTokens.spaceXs,
                    ),
                    child: Divider(
                      height: AppTokens.hairline,
                      thickness: AppTokens.hairline,
                      color: colors.rule,
                    ),
                  ),
                  AppMenuHeading(:final label) => Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppTokens.spaceSm,
                      AppTokens.spaceSm,
                      AppTokens.spaceSm,
                      AppTokens.spaceXs,
                    ),
                    child: Text(
                      label.toUpperCase(),
                      style: AppTypography.of(context).eyebrow
                          .copyWith(color: colors.inkMuted),
                    ),
                  ),
                },
            ],
          ),
        ),
      ),
    );
  }
}

/// An item of the menu: the wash under the pointer, the focus ring under
/// the keyboard, the face a little lower while pressed.
class _AppMenuItemRow extends StatelessWidget {
  const new({required this.item});

  final AppMenuItem item;

  @override
  Widget build(BuildContext context) {
    final onSelected = item.onSelected;
    return BaseMenuItem(
      onPressed: onSelected,
      child: Builder(
        builder: (context) {
          final colors = AppColors.of(context);
          final states = BaseMenuItem.statesOf(context);
          final disabled = onSelected == null;
          final ink = disabled
              ? colors.inkDisabled
              : item.destructive
              ? colors.text(AppTone.negative)
              : colors.ink;
          final lit =
              states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused) ||
              states.contains(WidgetState.pressed);
          final focused = states.contains(WidgetState.focused);
          final textStyle = Theme.of(context).textTheme.bodyMedium
              ?.copyWith(color: ink);
          return Container(
            constraints: const BoxConstraints(minHeight: AppTokens.minTarget),
            padding: const EdgeInsets.symmetric(
              horizontal: AppTokens.spaceSm,
              vertical: AppTokens.spaceXs,
            ),
            decoration: BoxDecoration(
              color: lit && !disabled ? colors.wash : null,
              borderRadius: const BorderRadius.all(
                Radius.circular(AppTokens.radiusSm),
              ),
            ),
            foregroundDecoration: AppDecorations.focusRing(
              colors,
              focused: focused,
              radius: const BorderRadius.all(
                Radius.circular(AppTokens.radiusSm),
              ),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: AppTokens.iconMd,
                  child: item.icon == null
                      ? null
                      : Icon(item.icon, size: AppTokens.iconMd, color: ink),
                ),
                const SizedBox(width: AppTokens.spaceSm),
                Expanded(
                  child: Text(
                    item.label,
                    style: textStyle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (item.hint case final hint?) ...[
                  const SizedBox(width: AppTokens.spaceSm),
                  Text(
                    hint,
                    style: AppTypography.of(context).data
                        .copyWith(color: colors.inkMuted),
                  ),
                ],
                if (item.selected) ...[
                  const SizedBox(width: AppTokens.spaceSm),
                  Icon(LucideIcons.check, size: AppTokens.iconSm, color: ink),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The entries of an [AppMenu] as the rows of a sheet — the menu's other
/// shape, on a phone: the sheet route that shows them puts this in its
/// body. [onPicked] runs before an item's action: the sheet closes first.
class AppMenuSheetList extends StatelessWidget {
  const new({super.key, required this.entries, this.onPicked});

  final List<AppMenuEntry> entries;

  /// What picking an item does before its action — the sheet's pop.
  final Future<void> Function()? onPicked;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, entry) in entries.indexed)
          switch (entry) {
            AppMenuItem(:final label, :final icon, :final onSelected) =>
              AppListRow(
                key: ValueKey<String>('app-menu-row:$label'),
                selected: entry.selected,
                showDivider:
                    index < entries.length - 1 &&
                    entries[index + 1] is AppMenuItem,
                leading: icon == null
                    ? null
                    : Icon(
                        icon,
                        color: entry.destructive
                            ? colors.text(AppTone.negative)
                            : null,
                      ),
                title: Text(
                  label,
                  style: entry.destructive
                      ? TextStyle(color: colors.text(AppTone.negative))
                      : null,
                ),
                subtitle: entry.hint == null ? null : Text(entry.hint!),
                onTap: onSelected == null
                    ? null
                    : () async {
                        await onPicked?.call();
                        onSelected();
                      },
              ),
            AppMenuDivider() => Divider(
              height: AppTokens.spaceMd,
              thickness: AppTokens.hairline,
              color: colors.rule,
            ),
            AppMenuHeading(:final label) => Padding(
              padding: const EdgeInsets.only(
                top: AppTokens.spaceSm,
                bottom: AppTokens.spaceXs,
              ),
              child: Text(
                label.toUpperCase(),
                style: AppTypography.of(context).eyebrow
                    .copyWith(color: colors.inkMuted),
              ),
            ),
          },
      ],
    );
  }
}
