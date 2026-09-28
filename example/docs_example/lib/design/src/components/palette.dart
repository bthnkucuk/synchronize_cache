import 'dart:math' as math;

import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/masthead_action.dart';
import 'package:docs_example/design/src/components/pending.dart';
import 'package:docs_example/design/src/focus_return.dart';
import 'package:docs_example/design/src/hard_shadow.dart';
import 'package:docs_example/design/src/over_page.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A key of the keyboard, printed like a keycap: `⌘K`, `esc`, `↵`, `↑`.
///
/// Mono on the wash, a hairline of muted ink around it. It says which key
/// does something; it is never the thing to press.
class AppKeyHint extends StatelessWidget {
  const new(this.label, {super.key});

  final String label;

  /// How the platform writes "the command key and [key]": `⌘K` on Apple's
  /// systems, `Ctrl K` elsewhere — a browser included, from the system it
  /// runs on.
  static String command(String key) => switch (defaultTargetPlatform) {
    TargetPlatform.macOS || TargetPlatform.iOS => '⌘$key',
    _ => 'Ctrl $key',
  };

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return ExcludeSemantics(
      child: Container(
        padding: const .symmetric(
          horizontal: AppTokens.spaceXs + AppTokens.space2xs,
          vertical: AppTokens.space2xs,
        ),
        decoration: BoxDecoration(
          color: colors.wash,
          borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
          border: Border.all(color: colors.inkMuted, width: AppTokens.hairline),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: AppTypography.of(context).data
              .copyWith(color: colors.inkMuted, height: 1.2),
        ),
      ),
    );
  }
}

/// Where the site's search lives in the masthead: a button that looks like
/// the field it opens — the search icon, a placeholder and the keyboard
/// shortcut — or, [compact], the search icon alone.
///
/// It opens the search; it takes no text itself. The search is a palette
/// over the page ([AppPalette]), which is where the typing happens.
///
/// It is a masthead action ([AppMastheadAction]): the field is drawn in the
/// masthead's style, [AppTokens.mastheadActionHeight] tall; the icon alone
/// is an `IconButton`, which the masthead draws the same way.
class AppSearchTrigger extends StatelessWidget {
  const new({
    super.key,
    required this.onPressed,
    this.label = 'Search the docs…',
    this.shortcut,
    this.compact = false,
    this.width = 260,
  });

  final VoidCallback onPressed;

  /// The placeholder, and — without the ellipsis — what a screen reader
  /// and the tooltip say.
  final String label;

  /// The key that opens the search from anywhere, as [AppKeyHint.command]
  /// writes it. Not shown when [compact].
  final String? shortcut;

  /// The icon alone: a phone's masthead has no room for a field.
  final bool compact;

  /// How wide the field is when it is not [compact].
  final double width;

  String get _name => label.replaceAll('…', '').trim();

  @override
  Widget build(BuildContext context) {
    if (compact) {
      return IconButton(
        tooltip: _name,
        onPressed: onPressed,
        icon: const Icon(LucideIcons.search),
      );
    }
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final shortcut = this.shortcut;
    return Semantics(
      button: true,
      label: shortcut == null ? _name : '$_name, $shortcut',
      excludeSemantics: true,
      child: Tooltip(
        message: shortcut == null ? _name : '$_name ($shortcut)',
        child: AppMastheadFrame(
          width: width,
          onTap: onPressed,
          child: Row(
            children: [
              Icon(
                LucideIcons.search,
                size: AppTokens.iconSm,
                color: colors.inkMuted,
              ),
              const SizedBox(width: AppTokens.spaceSm),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.inkMuted,
                  ),
                ),
              ),
              if (shortcut != null) ...[
                const SizedBox(width: AppTokens.spaceSm),
                AppKeyHint(shortcut),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A palette over the site: the search, and anything else that is typed
/// into and picked from — a panel at the top of the window over a flat ink
/// scrim, the page it was opened on still there beneath.
///
/// It is a route with a path of its own, like a sheet: the router presents
/// it through [AppPalettePage], which places the panel — at the top,
/// centered — and keeps it clear of the keyboard. Back, Esc and a tap on
/// the scrim close it; what was under it never went away.
///
/// The panel is a sheet of paper with an ink outline: on a tablet or a
/// desktop it floats, at most [AppTokens.sheetMaxWidth] wide, with four
/// rounded corners and a hard shadow; on a phone it runs edge to edge under
/// the status bar, its bottom corners rounded. It is as tall as what it
/// holds, and [body] scrolls in what is left of the height it is given.
class AppPalette extends StatelessWidget {
  const new({
    super.key,
    required this.field,
    required this.body,
    this.filters,
    this.footer,
  });

  /// What is typed into — usually an [AppPaletteInput].
  final Widget field;

  /// Chips under the field: how the answers are narrowed or ordered.
  final Widget? filters;

  /// The answers. It gets the height that is left and scrolls in it.
  final Widget body;

  /// A line under the answers: the keys, a count.
  final Widget? footer;

  /// Whether a palette in a window of [width] floats (a tablet, a desktop)
  /// or runs edge to edge (a phone).
  static bool floatsAt(double width) => width >= AppTokens.compactBreakpoint;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final floating = floatsAt(MediaQuery.sizeOf(context).width);
    final rule = BorderSide(color: colors.ink, width: AppTokens.borderWidth);
    const radius = Radius.circular(AppTokens.radiusLg);
    const inner = Radius.circular(AppTokens.radiusLg - AppTokens.borderWidth);
    return Material(
      color: colors.sheet,
      shape: AppHardShadowBorder(
        side: rule,
        borderRadius: floating
            ? const .all(radius)
            : const .vertical(bottom: radius),
        shadowOffset: floating
            ? const Offset(AppTokens.shadowLg, AppTokens.shadowLg)
            : Offset.zero,
        shadowColor: colors.shadow,
      ),
      child: ClipRRect(
        borderRadius: floating
            ? const .all(inner)
            : const .vertical(bottom: inner),
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeBottom: true,
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .stretch,
            children: [
              field,
              if (filters != null)
                Padding(
                  padding: const .fromLTRB(
                    AppTokens.spaceMd,
                    0,
                    AppTokens.spaceMd,
                    AppTokens.spaceSm,
                  ),
                  child: filters,
                ),
              DecoratedBox(
                decoration: BoxDecoration(border: Border(top: rule)),
              ),
              // The answers change as the reader types: the panel's
              // edge follows them instead of jumping.
              Flexible(child: AppAnimatedBody(child: body)),
              if (footer != null)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.wash,
                    border: Border(
                      top: BorderSide(
                        color: colors.rule,
                        width: AppTokens.hairline,
                      ),
                    ),
                  ),
                  child: Padding(
                    padding: const .symmetric(
                      horizontal: AppTokens.spaceMd,
                      vertical: AppTokens.spaceSm,
                    ),
                    child: footer,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Where a palette route puts its palette: at the top of the window, a
/// tenth of the way down on a tablet or a desktop and under the status bar
/// on a phone, centered and at most [AppTokens.sheetMaxWidth] wide where it
/// floats, and never under the keyboard.
class _PalettePlace extends StatelessWidget {
  const new({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final floating = AppPalette.floatsAt(media.size.width);
    return Padding(
      padding: .fromLTRB(
        floating ? AppTokens.spaceLg : 0,
        floating
            ? math.max(AppTokens.spaceLg, media.size.height * 0.1)
            : media.padding.top,
        floating ? AppTokens.spaceLg : 0,
        media.viewInsets.bottom +
            (floating ? AppTokens.spaceLg : AppTokens.space2xl),
      ),
      child: Align(
        alignment: .topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: floating ? AppTokens.sheetMaxWidth : double.infinity,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The field of an [AppPalette]: the search icon, the text, and a way out
/// — the `esc` key on a keyboard, a close button on a phone.
///
/// No outline of its own: the palette is the frame. To a screen reader the
/// field is named by [semanticsLabel] (its placeholder when there is none),
/// and the way out is a button of its own: a label around the field used
/// to take the whole palette's words along into the field's name — the
/// close key, the keys under the list (QA 2026-09-28 #8).
class AppPaletteInput extends StatelessWidget {
  const new({
    super.key,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.onClose,
    this.autofocus = true,
    this.semanticsLabel,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Closes the palette.
  final VoidCallback? onClose;
  final bool autofocus;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    final keyboard =
        MediaQuery.sizeOf(context).width >= AppTokens.compactBreakpoint;
    final style = theme.textTheme.titleMedium?.copyWith(
      color: colors.ink,
      fontWeight: .w500,
    );
    return Padding(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceXs,
        AppTokens.spaceXs,
        AppTokens.spaceXs,
      ),
      child: Row(
        children: [
          Icon(LucideIcons.search, size: AppTokens.iconMd, color: colors.ink),
          const SizedBox(width: AppTokens.spaceSmPlus),
          Expanded(
            // A node of its own: the field, named — also once something is
            // typed, when the placeholder is gone — and nothing else.
            child: Semantics(
              container: true,
              label: semanticsLabel ?? hintText,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                autofocus: autofocus,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                textInputAction: TextInputAction.search,
                style: style,
                decoration: InputDecoration(
                  hint: ExcludeSemantics(
                    child: Text(
                      hintText,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: style?.copyWith(color: colors.inkMuted),
                    ),
                  ),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const .symmetric(vertical: AppTokens.spaceMd),
                ),
              ),
            ),
          ),
          if (onClose != null)
            keyboard
                ? Padding(
                    padding: const .symmetric(horizontal: AppTokens.spaceSm),
                    child: Tooltip(
                      message: 'Close (Esc)',
                      excludeFromSemantics: true,
                      child: Semantics(
                        container: true,
                        button: true,
                        label: 'Close',
                        child: InkWell(
                          onTap: onClose,
                          borderRadius: const .all(
                            Radius.circular(AppTokens.radiusSm),
                          ),
                          child: const Padding(
                            padding: .all(AppTokens.spaceXs),
                            child: AppKeyHint('esc'),
                          ),
                        ),
                      ),
                    ),
                  )
                : IconButton(
                    tooltip: 'Close',
                    onPressed: onClose,
                    icon: const Icon(LucideIcons.x),
                  ),
        ],
      ),
    );
  }
}

/// The page of a palette route: what the router puts on the navigator for
/// a route presented as an [AppPalette] — with zenrouter,
/// `StackTransition.custom(builder: …, pageBuilder: (context, key, child) =>
/// AppPalettePage(key: key, child: child))`.
///
/// The route it makes is [AppPaletteRoute]: transparent, over the design's
/// flat scrim — no blur, which would cost a pass over the whole window on
/// every frame of the web build.
class AppPalettePage<T> extends Page<T> {
  const new({
    required this.child,
    super.key,
    this.barrierLabel,
    super.name,
    super.arguments,
    super.restorationId,
  });

  /// The palette.
  final Widget child;

  /// What a screen reader calls the scrim; Material's "Dismiss" when null.
  final String? barrierLabel;

  /// How long the palette takes to come — something that enters, the
  /// design's [AppMotion.slow] — and to go, a little faster. The scrim
  /// fades with it, both ways.
  static const Duration enterDuration = AppMotion.slow;
  static const Duration exitDuration = Duration(milliseconds: 200);

  @override
  Route<T> createRoute(BuildContext context) {
    final reduced = AppMotion.reduced(context);
    return AppPaletteRoute<T>(
      settings: this,
      barrierColor: AppColors.of(context).scrim,
      barrierLabel:
          barrierLabel ??
          MaterialLocalizations.of(context).modalBarrierDismissLabel,
      duration: reduced ? Duration.zero : enterDuration,
      reverseDuration: reduced ? Duration.zero : exitDuration,
      child: child,
    );
  }
}

/// The route behind [AppPalettePage]: a transparent [PageRoute] that keeps
/// the page beneath it painted and mounted, dims it with the scrim, and
/// fades its palette in while it drops the last 2 % into place — out the
/// same way, back up and faded, the scrim with it.
///
/// A tap on the scrim, Esc and the back button pop it. The page beneath
/// does not move while it comes and goes.
///
/// It is modal for the keyboard too: the focus stays in the palette while
/// it is open ([_PaletteFocusTrap]) — Tab and Shift+Tab go round inside it,
/// and Esc, wherever the focus is in it, reaches the route — and once it
/// has closed, the focus is back where it was when it opened
/// ([AppFocusReturn]); while it closes, a toast waits ([AppOverPage]).
class AppPaletteRoute<T> extends PageRoute<T>
    with AppFocusReturn<T>, AppOverPage<T> {
  new({
    required this.child,
    required this.barrierColor,
    required this.barrierLabel,
    super.settings,
    this.duration = AppPalettePage.enterDuration,
    this.reverseDuration = AppPalettePage.exitDuration,
  });

  /// The palette, when the route was not made from an [AppPalettePage];
  /// a page's own child wins, so a router that rebuilds the page updates
  /// the palette.
  final Widget child;
  final Duration duration;
  final Duration reverseDuration;

  @override
  final Color barrierColor;

  @override
  final String barrierLabel;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  /// The scrim darkens and clears on the palette's own curve.
  @override
  Curve get barrierCurve => AppMotion.enter;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => duration;

  @override
  Duration get reverseTransitionDuration => reverseDuration;

  /// The page beneath stays where it is.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _PaletteFocusTrap(
    route: this,
    child: _PalettePlace(
      child: switch (settings) {
        final AppPalettePage<T> page => page.child,
        _ => child,
      },
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.enter,
      reverseCurve: AppMotion.exit,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, -0.02),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Keeps the keyboard's focus in a palette while its route is the one on
/// top.
///
/// The palette sits in a focus scope of its own, a closed loop: Tab and
/// Shift+Tab go round inside it and never reach the page beneath. And when
/// something beneath takes the focus anyway — Flutter hands a navigator's
/// enclosing scope the focus a moment after a route is added to it, so a
/// section of the site that adds a page while the palette covers it pulls
/// the focus under the scrim, where Esc no longer reaches the palette — the
/// palette takes it back. Focus outside the palette's navigator (the
/// browser's own, a debug overlay) is left alone, and so is the focus
/// while the palette is on its way out.
class _PaletteFocusTrap extends StatefulWidget {
  const new({required this.route, required this.child});

  final ModalRoute<Object?> route;
  final Widget child;

  @override
  State<_PaletteFocusTrap> createState() => _PaletteFocusTrapState();
}

class _PaletteFocusTrapState extends State<_PaletteFocusTrap> {
  final _scope = FocusScopeNode(debugLabel: 'AppPalette');

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_keepFocus);
  }

  void _keepFocus() {
    final route = widget.route;
    if (!route.isCurrent || !route.isActive) return;
    final status = route.animation?.status;
    if (status == AnimationStatus.reverse ||
        status == AnimationStatus.dismissed) {
      return;
    }
    final focus = FocusManager.instance.primaryFocus;
    final beneath = route.navigator?.focusNode;
    if (focus == null || beneath == null) return;
    if (focus == _scope || focus.ancestors.contains(_scope)) return;
    if (!focus.ancestors.contains(beneath)) return;
    _scope.requestFocus();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_keepFocus);
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scope, child: widget.child);
}
