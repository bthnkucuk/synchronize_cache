import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/chrome_scroll.dart';
import 'package:docs_example/design/src/components/masthead_action.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/components/window_row.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/toast.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zentoast/zentoast.dart';

/// The demo as an app of its own inside the site: a sheet of paper with a
/// title bar, the app's navigation and its content.
///
/// It is the frame of the whole demo — the demo's layout route draws one
/// around everything the demo shows — never a wrapper around one screen.
/// The site's masthead stays outside it, above it.
///
/// - The title bar, on the wash over a 2 px ink rule: [logo] and [title]
///   (the app's name), [leading] after them (the device and user pills),
///   [trailing] before the window buttons (the online/offline stamp), and
///   the window buttons a web page can honor: a new window ([onNew] — the
///   demo's "New device"), maximize/restore ([onMaximizedChanged]) and
///   close ([onClose]). A button whose callback is null is not drawn. A double click on the title bar's empty part
///   maximizes and restores, as on a desktop. Its pills are laid out like
///   the site masthead's actions: each in an [AppMastheadAction] — one
///   height and one style whatever it is, hit [AppTokens.minTarget] tall —
///   [AppTokens.mastheadGap] from one outline to the next, a pill with
///   nothing to show taking no gap. A pill adds no padding of its own.
/// - [tabStrip] — an `AppTabStrip` — over [body].
/// - [sidebar] — an `AppSidebar` — at the start, from
///   [AppTokens.compactBreakpoint] on; on a phone [bottomBar] — an
///   `AppWindowBottomBar` — under the body instead. Given only one of the
///   two, the window shows it at every width. While the keyboard is up the
///   bottom bar steps aside — the keyboard covers it, as it covers a
///   phone's own tab bar — and the body keeps the room above the keyboard.
///
/// The width decides, not the platform. Below
/// [AppTokens.compactBreakpoint] the window keeps [AppTokens.spaceSm] of
/// page around it and its title bar moves [leading] to a second line; up
/// to [AppTokens.expandedBreakpoint] the sidebar is a rail of icons; wider,
/// the sidebar is open and the window stops at [AppTokens.windowMaxWidth],
/// centered. [maximized] fills all the space the window is given — no
/// margin, no outline, no shadow, the safe areas kept inside — and is the
/// caller's state: the window only asks for it through
/// [onMaximizedChanged].
///
/// Inside an [AppWindowRow] — several windows side by side — the window
/// takes its margin from the row, and only the one the reader is in keeps
/// the deep hard shadow; the others lie lower ([AppTokens.shadowSm]).
///
/// It needs a bounded width and height: the page under the site's
/// masthead. Inside, the window is the world: the body's `MediaQuery` size
/// is the body's own and the safe-area padding is gone, so the screens in
/// it adapt to the window, not to the browser; with [scopeToasts] the
/// toasts shown from anywhere in the window appear over the body. [AppWindow.sizeOf] tells a widget
/// inside which size class the window is in. Resizing across the
/// breakpoints and maximizing keep the body's state: only the chrome around
/// it changes.
class AppWindow extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.body,
    this.logo,
    this.leading = const <Widget>[],
    this.trailing = const <Widget>[],
    this.tabStrip,
    this.sidebar,
    this.bottomBar,
    this.maximized = false,
    this.onMaximizedChanged,
    this.onClose,
    this.closeTooltip = 'Close',
    this.onNew,
    this.newTooltip = 'New window',
    this.margin,
    this.scopeToasts = true,
  });

  /// The app's name, in the title bar.
  final String title;

  /// What the app shows: the demo's navigator.
  final Widget body;

  /// The app's mark before its name, e.g. `AppLogo.mark(size: 24)`.
  final Widget? logo;

  /// After the name: the device and the user pills.
  final List<Widget> leading;

  /// Before the window buttons: the online/offline stamp or the status
  /// pill.
  final List<Widget> trailing;

  /// Over the body: the open tabs.
  final Widget? tabStrip;

  /// The navigation column at the window's start: an `AppSidebar`. It
  /// sizes its own width, at most [AppTokens.windowSidebarWidth].
  final Widget? sidebar;

  /// The navigation of a phone, under the body: an `AppWindowBottomBar`.
  final Widget? bottomBar;

  /// Whether the window fills all the space it is given.
  final bool maximized;

  /// Asked with the opposite of [maximized] by the maximize/restore button
  /// and by a double click on the title bar. Null: no such button.
  final ValueChanged<bool>? onMaximizedChanged;

  /// The close button: back to the site. Null: no close button.
  final VoidCallback? onClose;

  /// What the close button says, e.g. "Back to the docs".
  final String closeTooltip;

  /// The button that opens another window next to this one — the demo's
  /// "New device". Null: no such button.
  final VoidCallback? onNew;

  /// What the new-window button says, e.g. "New device".
  final String newTooltip;

  /// The page kept around a window that is not maximized; by default
  /// [AppTokens.spaceSm] on a phone, [AppTokens.spaceMd] on a tablet,
  /// [AppTokens.spaceLg] on a desktop — or, in an [AppWindowRow], the
  /// row's. It holds the hard shadow, so keep it at least
  /// [AppTokens.shadowLg] to the right and below.
  final EdgeInsets? margin;

  /// Whether toasts shown from inside the window — its body, its title
  /// bar, its navigation — appear over the body instead of in the site's
  /// corner. On by default: the demo's toasts belong to the demo.
  final bool scopeToasts;

  /// The size class of the [AppWindow] around [context], from the width
  /// the window was given (not the browser's); null outside a window.
  static AppWindowSize? sizeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_AppWindowScope>()?.size;

  static EdgeInsets _marginFor(AppWindowSize size) => switch (size) {
    AppWindowSize.compact => const EdgeInsets.all(AppTokens.spaceSm),
    AppWindowSize.medium => const EdgeInsets.all(AppTokens.spaceMd),
    AppWindowSize.expanded => const EdgeInsets.all(AppTokens.spaceLg),
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      assert(
        constraints.hasBoundedWidth && constraints.hasBoundedHeight,
        'AppWindow needs a bounded width and height: put it where a page '
        'goes (the body of a Scaffold), not inside a scroll view.',
      );
      final colors = AppColors.of(context);
      final size = AppWindowSize.fromWidth(constraints.maxWidth);
      final compact = size == AppWindowSize.compact;
      final safe = MediaQuery.paddingOf(context);
      final rowMargin = AppWindowRow.windowMarginOf(context);
      // In a row, the window the reader is not in lies lower.
      final depth = AppWindowRow.isFocused(context)
          ? AppTokens.shadowLg
          : AppTokens.shadowSm;
      // Not maximized, the window stands inside the safe area; maximized,
      // it reaches the screen's edges and keeps the safe area inside.
      final outer = maximized
          ? EdgeInsets.zero
          : (margin ?? rowMargin ?? _marginFor(size)) + safe;
      final inside = maximized ? safe : EdgeInsets.zero;
      final width = math.max(
        0.0,
        math.min(
          constraints.maxWidth - outer.horizontal,
          maximized ? double.infinity : AppTokens.windowMaxWidth,
        ),
      );
      final height = math.max(0.0, constraints.maxHeight - outer.vertical);
      final showSidebar = sidebar != null && (!compact || bottomBar == null);
      // The keyboard covers the bottom bar, as it covers a phone's own tab
      // bar: the page's Scaffold shrinks the window to the room above the
      // keyboard, and the bar would take that room from the body (an
      // iPhone's search tab had 29 pt left under its kind chips). The
      // Scaffold also takes the keyboard out of the body's MediaQuery, so
      // the view says whether it is up — read at every layout, which the
      // keyboard's coming and going cause.
      final keyboard = View.maybeOf(context)?.viewInsets.bottom ?? 0;
      final showBottomBar = bottomBar != null && !showSidebar && keyboard == 0;

      // One tree in every state: a resize or a maximize changes the
      // chrome around the body, never the body's place in the tree.
      final content = Padding(
        padding: EdgeInsets.fromLTRB(inside.left, 0, inside.right, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TitleBar(
              title: title,
              logo: logo,
              leading: leading,
              trailing: trailing,
              compact: compact,
              maximized: maximized,
              onMaximizedChanged: onMaximizedChanged,
              onClose: onClose,
              closeTooltip: closeTooltip,
              onNew: onNew,
              newTooltip: newTooltip,
              topInset: inside.top,
            ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showSidebar) ...[
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: AppTokens.windowSidebarWidth,
                      ),
                      child: sidebar,
                    ),
                    ColoredBox(
                      color: colors.ink,
                      child: const SizedBox(width: AppTokens.borderWidth),
                    ),
                  ],
                  Expanded(
                    key: const ValueKey<String>('app-window-content'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ?tabStrip,
                        Expanded(
                          key: const ValueKey<String>('app-window-body'),
                          child: _WindowBody(
                            scopeToasts: scopeToasts,
                            child: body,
                          ),
                        ),
                        if (showBottomBar) bottomBar!,
                        SizedBox(height: inside.bottom),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

      final window = DecoratedBox(
        decoration: maximized
            ? BoxDecoration(color: colors.paper)
            : AppDecorations.raised(
                colors,
                fill: colors.paper,
                radius: AppTokens.radiusLg,
                depth: depth,
              ),
        child: Padding(
          padding: EdgeInsets.all(maximized ? 0 : AppTokens.borderWidth),
          child: ClipRRect(
            borderRadius: BorderRadius.all(
              Radius.circular(
                maximized ? 0 : AppTokens.radiusLg - AppTokens.borderWidth,
              ),
            ),
            child: MediaQuery.removePadding(
              context: context,
              removeLeft: true,
              removeTop: true,
              removeRight: true,
              removeBottom: true,
              // The window's own toasts: shown from anywhere in it — a
              // pill, a tab, the body — they appear in the body. The
              // Material gives the chrome its text style and ink even where
              // no Scaffold is around the window.
              child: Material(
                type: MaterialType.transparency,
                child: scopeToasts
                    ? ToastProvider.create(child: content)
                    : content,
              ),
            ),
          ),
        ),
      );

      return _AppWindowScope(
        size: size,
        child: Padding(
          padding: outer,
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              key: const ValueKey<String>('app-window-frame'),
              width: width,
              height: height,
              child: window,
            ),
          ),
        ),
      );
    },
  );
}

class _AppWindowScope extends InheritedWidget {
  const new({required this.size, required super.child});

  final AppWindowSize size;

  @override
  bool updateShouldNotify(_AppWindowScope oldWidget) => oldWidget.size != size;
}

/// The body as the window's world: its `MediaQuery` size is its own, and
/// with [scopeToasts] the window's toasts appear over it (the provider is
/// the window's, so a toast from the title bar lands here too).
class _WindowBody extends StatelessWidget {
  const new({required this.scopeToasts, required this.child});

  final bool scopeToasts;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => MediaQuery(
      data: MediaQuery.of(context).copyWith(size: constraints.biggest),
      child: scopeToasts ? AppToastLayer(child: child) : child,
    ),
  );
}

enum _TitleSlot { name, leading, trailing, buttons }

/// The title bar: the name, the pills, the window buttons.
class _TitleBar extends StatelessWidget {
  const new({
    required this.title,
    required this.logo,
    required this.leading,
    required this.trailing,
    required this.compact,
    required this.maximized,
    required this.onMaximizedChanged,
    required this.onClose,
    required this.closeTooltip,
    required this.onNew,
    required this.newTooltip,
    required this.topInset,
  });

  final String title;
  final Widget? logo;
  final List<Widget> leading;
  final List<Widget> trailing;
  final bool compact;
  final bool maximized;
  final ValueChanged<bool>? onMaximizedChanged;
  final VoidCallback? onClose;
  final String closeTooltip;
  final VoidCallback? onNew;
  final String newTooltip;

  /// The status bar's height when the window reaches the screen's top.
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    // The bar grows with the text, never cuts it.
    final rowHeight =
        AppTokens.windowTitleBarHeight +
        2 * math.max(0.0, textScaler.scale(16) - 16);
    final onMaximizedChanged = this.onMaximizedChanged;
    final toggle = onMaximizedChanged == null
        ? null
        : () => onMaximizedChanged(!maximized);
    // A phone's bar is two lines: the name and the window buttons, then
    // every pill — the name is never squeezed for them.
    final secondLine = compact && (leading.isNotEmpty || trailing.isNotEmpty);

    final name = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (logo != null) ...[logo!, const SizedBox(width: AppTokens.spaceSm)],
        Flexible(
          // The name lets a double click through to the bar.
          child: IgnorePointer(
            child: Semantics(
              container: true,
              header: true,
              child: Text(
                title,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(color: colors.ink),
              ),
            ),
          ),
        ),
      ],
    );

    // A moment after a window of the row went, its buttons take no tap —
    // a pointer's or the accessibility tree's (AppWindowRow.isSettling).
    final buttons = IgnorePointer(
      ignoring: AppWindowRow.isSettling(context),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onNew != null)
            _WindowButton(
              icon: LucideIcons.plus,
              tooltip: newTooltip,
              tone: AppTone.info,
              onPressed: onNew!,
            ),
          if (toggle != null)
            _WindowButton(
              icon: maximized ? LucideIcons.minimize2 : LucideIcons.maximize2,
              tooltip: maximized ? 'Restore' : 'Maximize',
              tone: AppTone.accent,
              onPressed: toggle,
            ),
          if (onClose != null)
            _WindowButton(
              icon: LucideIcons.x,
              tooltip: closeTooltip,
              tone: AppTone.negative,
              onPressed: onClose!,
            ),
        ],
      ),
    );

    final firstRow = SizedBox(
      height: rowHeight,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Under everything: the empty part of the bar, which takes the
          // double click. Buttons and pills above it keep their own taps.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onDoubleTap: toggle,
          ),
          CustomMultiChildLayout(
            delegate: _TitleBarLayout(
              textDirection: Directionality.of(context),
            ),
            children: [
              LayoutId(id: _TitleSlot.name, child: name),
              if (!compact && leading.isNotEmpty)
                LayoutId(
                  id: _TitleSlot.leading,
                  child: ChromeScroll(
                    color: colors.wash,
                    child: _Pills(children: leading),
                  ),
                ),
              if (!compact && trailing.isNotEmpty)
                LayoutId(
                  id: _TitleSlot.trailing,
                  child: ChromeScroll(
                    color: colors.wash,
                    child: _Pills(children: trailing),
                  ),
                ),
              LayoutId(id: _TitleSlot.buttons, child: buttons),
            ],
          ),
        ],
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.wash,
        border: Border(
          bottom: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(top: topInset, bottom: AppTokens.borderWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            firstRow,
            if (secondLine)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppTokens.spaceSmPlus,
                  0,
                  AppTokens.spaceSmPlus,
                  AppTokens.spaceXs,
                ),
                // The leading pills at the start, the trailing ones at the
                // end; sideways, with a fade, when they do not fit.
                child: LayoutBuilder(
                  builder: (context, constraints) => ChromeScroll(
                    color: colors.wash,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: constraints.maxWidth,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _Pills(children: leading),
                          if (trailing.isNotEmpty)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: AppTokens.spaceSm,
                              ),
                              child: _Pills(children: trailing),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Lays the title bar out without ever overflowing it: the window buttons
/// first, then [_TitleSlot.trailing], then [_TitleSlot.leading] — each
/// leaving the name at least [_minName] — and the name in what is left.
/// The pills scroll sideways when they get less than they need; the name
/// ends in an ellipsis.
class _TitleBarLayout extends MultiChildLayoutDelegate {
  new({required this.textDirection});

  final TextDirection textDirection;

  static const double _start = AppTokens.spaceSmPlus;
  static const double _end = AppTokens.spaceXs;
  static const double _gap = AppTokens.spaceSm;
  static const double _minName = 128;

  @override
  void performLayout(Size size) {
    final height = size.height;
    var room = math.max(0.0, size.width - _start - _end);

    Size lay(_TitleSlot slot, double maxWidth) => layoutChild(
      slot,
      BoxConstraints(maxWidth: math.max(0.0, maxWidth), maxHeight: height),
    );

    final buttons = hasChild(_TitleSlot.buttons)
        ? lay(_TitleSlot.buttons, room)
        : Size.zero;
    room = math.max(0.0, room - buttons.width);

    var trailing = Size.zero;
    if (hasChild(_TitleSlot.trailing)) {
      trailing = lay(
        _TitleSlot.trailing,
        room - _gap - math.min(_minName, room / 2),
      );
      room = math.max(0.0, room - trailing.width - _gap);
    }

    var leading = Size.zero;
    if (hasChild(_TitleSlot.leading)) {
      leading = lay(_TitleSlot.leading, room - _gap - math.min(_minName, room));
      room = math.max(0.0, room - leading.width - _gap);
    }

    final name = lay(_TitleSlot.name, room);

    // x from the start edge, turned into a left offset.
    Offset at(double fromStart, Size child) => Offset(
      textDirection == TextDirection.ltr
          ? fromStart
          : size.width - fromStart - child.width,
      (height - child.height) / 2,
    );

    positionChild(_TitleSlot.name, at(_start, name));
    if (hasChild(_TitleSlot.leading)) {
      positionChild(
        _TitleSlot.leading,
        at(_start + name.width + _gap, leading),
      );
    }
    final buttonsStart = size.width - _end - buttons.width;
    if (hasChild(_TitleSlot.buttons)) {
      positionChild(_TitleSlot.buttons, at(buttonsStart, buttons));
    }
    if (hasChild(_TitleSlot.trailing)) {
      positionChild(
        _TitleSlot.trailing,
        at(buttonsStart - _gap - trailing.width, trailing),
      );
    }
  }

  @override
  bool shouldRelayout(_TitleBarLayout oldDelegate) =>
      oldDelegate.textDirection != textDirection;
}

/// The pills of a slot in a row, each an [AppMastheadAction],
/// [AppTokens.mastheadGap] from one outline to the next.
class _Pills extends StatelessWidget {
  const new({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppMastheadActionRow(
    // From hit area to hit area: each is hit this much beyond its outline
    // on either side.
    gap: AppTokens.mastheadGap - 2 * mastheadActionSlack,
    children: [for (final child in children) AppMastheadAction(child: child)],
  );
}

/// A window button: a small raised square with an icon, filled with its
/// tone's sticker on hover — yellow to maximize, tomato to close — and
/// sunk onto its shadow while pressed. [AppTokens.minTarget] square to hit.
class _WindowButton extends StatefulWidget {
  const new({
    required this.icon,
    required this.tooltip,
    required this.tone,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final AppTone tone;
  final VoidCallback onPressed;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  static const double _face = 30;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final lit = _hovered || _pressed;
    final ink = lit ? colors.stickerInk : colors.ink;
    const radius = BorderRadius.all(Radius.circular(AppTokens.radiusSm));
    final press = _pressed ? AppTokens.shadowSm : 0.0;
    return Semantics(
      container: true,
      button: true,
      label: widget.tooltip,
      child: AppTooltip(
        message: widget.tooltip,
        excludeFromSemantics: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onPressed,
            onHover: (value) => setState(() => _hovered = value),
            onFocusChange: (value) => setState(() => _focused = value),
            onHighlightChanged: (value) => setState(() => _pressed = value),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            customBorder: const RoundedRectangleBorder(borderRadius: radius),
            child: SizedBox.square(
              dimension: AppTokens.minTarget,
              child: Center(
                child: Transform.translate(
                  offset: Offset(press, press),
                  child: Container(
                    width: _face,
                    height: _face,
                    decoration: BoxDecoration(
                      color: lit ? colors.fill(widget.tone) : colors.sheet,
                      borderRadius: radius,
                      border: Border.all(
                        color: ink,
                        width: AppTokens.borderWidth,
                      ),
                      boxShadow: _pressed
                          ? null
                          : [
                              AppDecorations.hardShadow(
                                colors.shadow,
                                AppTokens.shadowSm,
                              ),
                            ],
                    ),
                    foregroundDecoration: AppDecorations.focusRing(
                      colors,
                      focused: _focused,
                      radius: radius,
                    ),
                    child: Icon(
                      widget.icon,
                      size: AppTokens.iconSm,
                      color: ink,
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
