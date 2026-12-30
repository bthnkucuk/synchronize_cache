import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/focus_return.dart';
import 'package:docs_example/design/src/focus_trap.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/over_page.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stupid_simple_sheet/stupid_simple_sheet.dart';

/// Sheets: a form, a pick list, a detail — anything that is not a screen of
/// its own.
///
/// A sheet is a place, and every sheet is a ROUTE with a path
/// (`/app/todos/:id/edit`, `/design/sort`): the browser's back button closes
/// it, a refresh brings it back over its parent, a link opens it. The router
/// presents such a route through [page] — with zenrouter,
/// `StackTransition.custom(builder: …, pageBuilder: (context, key, child) =>
/// AppSheet.page(key: key, child: child))` on a route that mixes in
/// `RouteTransition`. There is no other way to open one.
///
/// The route is [AppSheetRoute], a `stupid_simple_sheet` route: a sheet of
/// paper with an ink outline that slides up from the bottom, edge to edge on
/// a phone and floating, centered, at most [AppTokens.sheetMaxWidth] wide on
/// anything wider. The content scrolls inside the sheet when it is taller
/// than the sheet; give it a column, or an [AppSheetLayout] for a header and
/// actions that stay put.
abstract final class AppSheet {
  /// The page of a sheet route: what the router puts on the navigator for
  /// a route that is presented as a sheet. [key] is the route's key, so the
  /// navigator can tell one sheet from the next; [child] is the sheet's
  /// content, which scrolls by itself when it is taller than the sheet.
  ///
  /// A sheet that is not [dismissible] ignores taps on the barrier and the
  /// back gesture, and springs back when dragged down; its content has to
  /// offer the way out. [name] is the page's name, which a route observer
  /// logs it by. The other parameters are [AppSheetPage]'s.
  static Page<T> page<T>({
    required LocalKey key,
    required Widget child,
    bool dismissible = true,
    String? name,
    String? restorationId,
    Motion motion = AppSheetPage.defaultMotion,
    bool draggable = true,
    SheetSnappingConfig snappingConfig = SheetSnappingConfig.full,
    bool originateAboveBottomViewInset = true,
    bool disableAdaptiveBehavior = false,
  }) => AppSheetPage<T>(
    key: key,
    dismissible: dismissible,
    name: name,
    restorationId: restorationId,
    motion: motion,
    draggable: draggable,
    snappingConfig: snappingConfig,
    originateAboveBottomViewInset: originateAboveBottomViewInset,
    disableAdaptiveBehavior: disableAdaptiveBehavior,
    child: child,
  );

  /// The padding that centers a sheet on a tablet or a desktop: at most
  /// [AppTokens.sheetMaxWidth] wide, floating [AppTokens.spaceLg] above the
  /// bottom edge. Nothing on a phone, where the sheet runs edge to edge.
  ///
  /// [width] is the width the sheet is given — its navigator's, which is
  /// the screen's only when the navigator fills the screen; the screen's
  /// when null. Centering by the screen in a narrower navigator (a section
  /// beside a rail, a column with a cap) pads the sheet down to a strip.
  static EdgeInsets adaptivePadding(BuildContext context, {double? width}) {
    width ??= MediaQuery.sizeOf(context).width;
    if (width < AppTokens.compactBreakpoint) return EdgeInsets.zero;
    final side = math.max(
      AppTokens.spaceLg,
      (width - AppTokens.sheetMaxWidth) / 2,
    );
    return EdgeInsets.fromLTRB(
      side,
      0,
      side,
      AppTokens.spaceLg + MediaQuery.paddingOf(context).bottom,
    );
  }
}

String? _barrierLabel(BuildContext context) =>
    Localizations.of<MaterialLocalizations>(
      context,
      MaterialLocalizations,
    )?.modalBarrierDismissLabel;

/// A sheet route as a [Page], for a navigator driven by a router. Build it
/// with [AppSheet.page].
class AppSheetPage<T> extends Page<T> {
  const new({
    required this.child,
    super.key,
    this.dismissible = true,
    this.motion = defaultMotion,
    this.draggable = true,
    this.snappingConfig = SheetSnappingConfig.full,
    this.originateAboveBottomViewInset = true,
    this.disableAdaptiveBehavior = false,
    super.name,
    super.arguments,
    super.restorationId,
  });

  /// The spring a sheet slides on.
  static const Motion defaultMotion = CupertinoMotion.smooth(
    duration: Duration(milliseconds: 400),
  );

  /// [motion], or a short plain slide when reduced motion is on.
  static Motion motionFor(BuildContext context, Motion motion) =>
      AppMotion.reduced(context)
      ? const CurvedMotion(Duration(milliseconds: 120), Curves.easeOut)
      : motion;

  /// The sheet's content.
  final Widget child;

  /// Whether a tap on the barrier, the back gesture or a drag closes it.
  final bool dismissible;

  final Motion motion;

  /// Whether the sheet follows a drag. A sheet that is draggable but not
  /// [dismissible] springs back.
  final bool draggable;

  final SheetSnappingConfig snappingConfig;

  /// Whether the sheet rises above the keyboard.
  final bool originateAboveBottomViewInset;

  /// When `true`, skips [AppSheet.adaptivePadding] (the tablet and desktop
  /// max-width centering). Set it when the sheet is presented inside a
  /// surface that is already padded — a navigator nested in another sheet —
  /// or the padding compounds and the inner sheet shrinks to a strip.
  final bool disableAdaptiveBehavior;

  @override
  Route<T> createRoute(BuildContext context) => AppSheetRoute<T>(
    settings: this,
    dismissible: dismissible,
    motion: motionFor(context, motion),
    draggable: draggable,
    snappingConfig: snappingConfig,
    originateAboveBottomViewInset: originateAboveBottomViewInset,
    disableAdaptiveBehavior: disableAdaptiveBehavior,
    barrierColor: AppColors.of(context).scrim,
    barrierLabel: _barrierLabel(context),
    child: child,
  );
}

/// The route behind [AppSheet.page]: a [StupidSimpleSheetRoute] with the
/// app's sheet around the content.
///
/// A route made from an [AppSheetPage] reads its content from the page, so
/// a router that rebuilds the page with new content updates the sheet.
/// While it is on top it keeps the keyboard — the focus is in it from its
/// first frame, Tab goes round inside it, Esc closes it
/// ([AppRouteFocusTrap]); once it has closed, the keyboard's focus is back
/// where it was when it opened ([AppFocusReturn]); while it closes, a toast
/// waits ([AppOverPage]).
class AppSheetRoute<T> extends StupidSimpleSheetRoute<T>
    with AppFocusReturn<T>, AppOverPage<T> {
  new({
    required super.child,
    super.settings,
    super.motion = AppSheetPage.defaultMotion,
    super.barrierColor,
    super.barrierLabel,
    super.draggable,
    super.snappingConfig,
    super.originateAboveBottomViewInset = true,
    this.dismissible = true,
    this.disableAdaptiveBehavior = false,
  }) : super(barrierDismissible: dismissible);

  final bool dismissible;

  /// See [AppSheetPage.disableAdaptiveBehavior].
  final bool disableAdaptiveBehavior;

  @override
  bool get opaque => false;

  /// A route added without a transition — a sheet page that is there when
  /// the navigator is built, as after a refresh — starts open.
  /// [TransitionRoute.didAdd] puts the controller at its upper bound, and
  /// stupid_simple_sheet's controller is unbounded: that would be infinity.
  @override
  void didAdd() {
    super.didAdd();
    controller?.value = effectiveSnappingConfig.initialSnap;
  }

  @override
  Widget buildContent(BuildContext context) {
    final page = settings;
    final content = page is AppSheetPage<T> ? page.child : child;
    // Laid out by the width the sheet is given — its navigator's — never
    // the screen's: a navigator narrower than the screen still gets a
    // sheet as wide as it can hold.
    Widget sheet = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final floating =
            !disableAdaptiveBehavior && width >= AppTokens.compactBreakpoint;
        return Padding(
          padding: disableAdaptiveBehavior
              ? EdgeInsets.zero
              : AppSheet.adaptivePadding(context, width: width),
          child: AppSheetSurface(
            floating: floating,
            showHandle: draggable,
            child: content,
          ),
        );
      },
    );
    if (!dismissible) sheet = PopScope<T>(canPop: false, child: sheet);
    // The keyboard stays in the sheet while it is on top ([AppRouteFocusTrap]).
    // A modal dialog to assistive technology, whose node takes the
    // browser's focus as the sheet opens (QA round 4, N31).
    return AppRouteFocusTrap(
      route: this,
      debugLabel: settings.name ?? 'AppSheet',
      asDialog: true,
      child: sheet,
    );
  }
}

/// The paper of a sheet: the ink outline, the drag handle, the safe area,
/// the height limit and the scrolling; a content that changes height moves
/// its edge smoothly ([AppAnimatedBody]). [AppSheetRoute] puts every sheet in
/// one; use it directly only for a sheet-like panel that is not a route.
class AppSheetSurface extends StatelessWidget {
  const new({
    super.key,
    required this.child,
    this.floating = false,
    this.showHandle = true,
  });

  final Widget child;

  /// A floating sheet (tablet, desktop) has four rounded corners and a hard
  /// shadow; an edge-to-edge one (phone) rounds its top corners only and
  /// keeps clear of the home indicator.
  final bool floating;

  final bool showHandle;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final media = MediaQuery.of(context);
    const radius = Radius.circular(AppTokens.radiusLg);
    final shape = AppHardShadowBorder(
      side: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
      borderRadius: floating
          ? const BorderRadius.all(radius)
          : const BorderRadius.vertical(top: radius),
      shadowOffset: floating
          ? const Offset(AppTokens.shadowLg, AppTokens.shadowLg)
          : Offset.zero,
      shadowColor: colors.shadow,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // Never under the status bar, and always a strip of the page above
        // it, so it reads as a sheet over something.
        final maxHeight = math.max(
          0.0,
          math.min(
            constraints.maxHeight - media.padding.top - AppTokens.spaceXl,
            constraints.maxHeight * 0.94,
          ),
        );
        final bodyHeight = math.max(
          0.0,
          maxHeight -
              (showHandle ? _DragHandle.height : AppTokens.spaceMd) -
              (floating ? 0 : media.padding.bottom),
        );
        return Align(
          alignment: .bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Material(
              color: colors.sheet,
              shape: shape,
              child: ClipRRect(
                borderRadius: floating
                    ? const BorderRadius.all(Radius.circular(8))
                    : const BorderRadius.vertical(top: Radius.circular(8)),
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  removeBottom: floating,
                  child: SafeArea(
                    top: false,
                    bottom: !floating,
                    child: Column(
                      mainAxisSize: .min,
                      crossAxisAlignment: .stretch,
                      children: [
                        if (showHandle)
                          const _DragHandle()
                        else
                          const SizedBox(height: AppTokens.spaceMd),
                        Flexible(
                          child: _SheetScope(
                            bodyHeight: bodyHeight,
                            padding: _bodyPadding,
                            // Content that changes height — a loader that
                            // gives way, a message that appears — moves
                            // the sheet's edge over [AppMotion.base],
                            // never in a jump.
                            child: AppAnimatedBody(
                              child: SingleChildScrollView(
                                padding: _bodyPadding,
                                child: child,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

const EdgeInsets _bodyPadding = EdgeInsets.fromLTRB(
  AppTokens.spaceLg,
  AppTokens.spaceXs,
  AppTokens.spaceLg,
  AppTokens.spaceLg,
);

/// What a sheet surface tells the [AppSheetLayout] inside it: the height of
/// the scrolling body, and the padding around it.
class _SheetScope extends InheritedWidget {
  const new({
    required this.bodyHeight,
    required this.padding,
    required super.child,
  });

  final double bodyHeight;
  final EdgeInsets padding;

  static _SheetScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SheetScope>();

  @override
  bool updateShouldNotify(_SheetScope oldWidget) =>
      bodyHeight != oldWidget.bodyHeight || padding != oldWidget.padding;
}

class _DragHandle extends StatelessWidget {
  const new();

  /// Its height with its padding.
  static const double height = AppTokens.spaceSmPlus + 5 + AppTokens.spaceSm;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const .only(
        top: AppTokens.spaceSmPlus,
        bottom: AppTokens.spaceSm,
      ),
      child: Center(
        child: Container(
          width: 40,
          height: 5,
          decoration: BoxDecoration(
            color: AppColors.of(context).ink,
            borderRadius: const .all(Radius.circular(3)),
          ),
        ),
      ),
    );
  }
}

/// A sheet with a header and actions that stay put while the body scrolls:
/// the layout of a form or a decision in a sheet.
///
/// The close button pops the sheet with no result; leave [showClose] on
/// unless the actions already offer a way out.
///
/// In a sheet it keeps to the height the sheet has — wherever it sits in
/// the sheet's content, wrapped in other widgets or not — so the body
/// scrolls and the actions stay in view; the sheet provides the margins.
/// Elsewhere (a dialog, a side panel) it brings its own margins and
/// needs a bounded height to pin its actions.
class AppSheetLayout extends StatelessWidget {
  const new({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions = const [],
    this.showClose = true,
  });

  final String title;
  final String? subtitle;
  final Widget body;

  /// Buttons, the main one last. Laid out at the end of the row, wrapping
  /// on a narrow sheet.
  final List<Widget> actions;
  final bool showClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final scope = _SheetScope.maybeOf(context);
    // In a sheet, the sheet's body padding is the margin.
    final side = scope == null ? AppTokens.spaceLg : 0.0;
    Widget layout = Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Padding(
          padding: .fromLTRB(
            side,
            0,
            scope == null ? AppTokens.spaceSm : 0,
            AppTokens.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: .start,
            children: [
              Expanded(
                child: Padding(
                  padding: const .only(top: AppTokens.spaceSm),
                  child: Column(
                    crossAxisAlignment: .start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.headlineSmall,
                        maxLines: 2,
                        overflow: .ellipsis,
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: AppTokens.spaceXs),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: .ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.inkMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (showClose)
                AppIconButton(
                  onPressed: () => Navigator.maybePop(context),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(LucideIcons.x),
                ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: .fromLTRB(
              side,
              AppTokens.spaceXs,
              side,
              AppTokens.spaceMd,
            ),
            child: body,
          ),
        ),
        if (actions.isNotEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: colors.ink,
                  width: AppTokens.borderWidth,
                ),
              ),
            ),
            child: Padding(
              padding: .fromLTRB(
                side,
                AppTokens.spaceSmPlus,
                side,
                scope == null ? AppTokens.spaceMd : 0,
              ),
              child: Wrap(
                alignment: .end,
                spacing: AppTokens.spaceSmPlus,
                runSpacing: AppTokens.spaceSmPlus,
                children: actions,
              ),
            ),
          ),
      ],
    );
    if (scope != null) {
      layout = ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(0.0, scope.bodyHeight - scope.padding.vertical),
        ),
        child: layout,
      );
    }
    return layout;
  }
}
