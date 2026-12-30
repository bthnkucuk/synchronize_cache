import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/tooltip.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:docs_example/design/src/typography.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// A row of pages with one on screen at a time — the operations of a sync
/// run, a page each — stepped with the arrows, a swipe, or the keyboard
/// (← and →, Home, End), and saying where it is: `2 of 4`, with a small
/// square per page up to [maxDots].
///
/// The page on screen is the caller's ([index], [onChanged]) — a route's
/// query, in the app — so a refresh or a link opens the same page. A page
/// is as tall as it is: the surface around it follows ([AppAnimatedBody],
/// built into every sheet). The next page slides in from the side it comes
/// from over [AppMotion.base]; at once where motion is reduced.
///
/// A screen reader hears the pager as one control — "Operation, 2 of 4" —
/// that increases and decreases; the arrows are buttons with tooltips, and
/// they are disabled at the ends.
class AppPager extends StatefulWidget {
  const new({
    super.key,
    required this.count,
    required this.index,
    required this.onChanged,
    required this.itemBuilder,
    this.itemLabel = 'Page',
    this.autofocus = false,
  });

  /// How many pages there are; at least one.
  final int count;

  /// The page on screen, 0-based.
  final int index;

  /// A page was picked: the caller shows it by passing its [index].
  final ValueChanged<int> onChanged;

  /// Builds page [index].
  final IndexedWidgetBuilder itemBuilder;

  /// What a page is, for the tooltips and a screen reader: `Operation`.
  final String itemLabel;

  /// Whether the pager takes the keyboard focus when it appears, so ← and →
  /// work at once.
  final bool autofocus;

  /// The most pages that get a square each; past it, only `2 of 14`.
  static const maxDots = 12;

  /// How fast a swipe must be to turn a page, in logical pixels a second.
  static const swipeVelocity = 240.0;

  @override
  State<AppPager> createState() => _AppPagerState();
}

class _AppPagerState extends State<AppPager> {
  /// The side the page on screen came from: 1 from the right, -1 from the
  /// left.
  int _from = 1;
  bool _focused = false;

  int get _index => widget.index.clamp(0, widget.count - 1);

  @override
  void didUpdateWidget(AppPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != oldWidget.index) {
      _from = widget.index > oldWidget.index ? 1 : -1;
    }
  }

  void _go(int index) {
    final next = index.clamp(0, widget.count - 1);
    if (next != _index) widget.onChanged(next);
  }

  void _previous() => _go(_index - 1);

  void _next() => _go(_index + 1);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _previous();
    } else if (key == LogicalKeyboardKey.arrowRight) {
      _next();
    } else if (key == LogicalKeyboardKey.home) {
      _go(0);
    } else if (key == LogicalKeyboardKey.end) {
      _go(widget.count - 1);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final index = _index;
    final label = widget.itemLabel;
    final lower = label.toLowerCase();
    final where = '${index + 1} of ${widget.count}';
    final bar = Row(
      children: [
        AppIconButton(
          tooltip: 'Previous $lower',
          onPressed: index == 0 ? null : _previous,
          icon: const Icon(LucideIcons.chevronLeft),
        ),
        Expanded(
          child: Semantics(
            container: true,
            liveRegion: true,
            label: label,
            value: where,
            increasedValue: index + 1 < widget.count
                ? '${index + 2} of ${widget.count}'
                : null,
            decreasedValue: index > 0 ? '$index of ${widget.count}' : null,
            onIncrease: index + 1 < widget.count ? _next : null,
            onDecrease: index > 0 ? _previous : null,
            child: ExcludeSemantics(
              child: AnimatedContainer(
                duration: AppMotion.duration(context, AppMotion.fast),
                padding: const .symmetric(
                  horizontal: AppTokens.spaceSm,
                  vertical: AppTokens.spaceXs,
                ),
                decoration: BoxDecoration(
                  borderRadius: const .all(Radius.circular(AppTokens.radiusSm)),
                  border: Border.all(
                    color: _focused ? colors.focus : Colors.transparent,
                    width: AppTokens.focusWidth,
                  ),
                ),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: AppTokens.spaceSm,
                  runSpacing: AppTokens.spaceXs,
                  children: [
                    if (widget.count <= AppPager.maxDots)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var page = 0; page < widget.count; page++)
                            Padding(
                              padding: const .symmetric(
                                horizontal: AppTokens.space2xs,
                              ),
                              child: _Dot(
                                current: page == index,
                                onTap: () => _go(page),
                              ),
                            ),
                        ],
                      ),
                    Text(
                      where,
                      style: AppTypography.of(context).data
                          .copyWith(color: colors.inkMuted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        AppIconButton(
          tooltip: 'Next $lower',
          onPressed: index + 1 >= widget.count ? null : _next,
          icon: const Icon(LucideIcons.chevronRight),
        ),
      ],
    );

    final reduced = AppMotion.reduced(context);
    final page = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (velocity <= -AppPager.swipeVelocity) _next();
        if (velocity >= AppPager.swipeVelocity) _previous();
      },
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : AppMotion.base,
        switchInCurve: AppMotion.enter,
        switchOutCurve: AppMotion.exit,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, animation) {
          final incoming = child.key == ValueKey(index);
          final side = (incoming ? _from : -_from).toDouble();
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0.08 * side, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(index),
          child: widget.itemBuilder(context, index),
        ),
      ),
    );

    return Focus(
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      onFocusChange: (focused) => setState(() => _focused = focused),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bar,
          const SizedBox(height: AppTokens.spaceSmPlus),
          page,
        ],
      ),
    );
  }
}

/// A page's square: ink for the one on screen, an outline for the others.
class _Dot extends StatelessWidget {
  const new({required this.current, required this.onTap});

  final bool current;
  final VoidCallback onTap;

  static const double _side = 8;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const .symmetric(vertical: AppTokens.spaceXs),
        child: Container(
          width: _side,
          height: _side,
          decoration: BoxDecoration(
            color: current ? colors.ink : Colors.transparent,
            border: Border.all(color: colors.ink, width: AppTokens.hairline),
            borderRadius: const .all(Radius.circular(AppTokens.space2xs)),
          ),
        ),
      ),
    );
  }
}
