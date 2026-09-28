import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/masthead_action.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:flutter/material.dart';

/// One destination of the app's navigation: what [AppNavRail] and
/// [AppBottomBar] show for it.
class AppDestination {
  const new({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });

  final String label;
  final Widget icon;
  final Widget selectedIcon;
}

/// The masthead: the app bar on the paper, closed by a 2 px ink rule (the
/// theme's), its actions kept off the window's edge.
///
/// A piece, not a frame: the layout route that owns the screen puts it in
/// its `Scaffold` as the `appBar`, next to an [AppNavRail] or an
/// [AppBottomBar] and the content.
///
/// Its row of actions — [search], then [actions] — is laid out by the
/// design: every action in an [AppMastheadAction], one height and one style
/// whatever it is, [AppTokens.mastheadGap] from one outline to the next, an
/// action with nothing to show taking no gap.
class AppMasthead extends StatelessWidget implements PreferredSizeWidget {
  const new({
    super.key,
    this.title,
    this.leading,
    this.search,
    this.actions = const [],
  });

  final Widget? title;

  /// The leading widget; a back button is implied when the route can pop
  /// and this is null.
  final Widget? leading;

  /// The search trigger — an icon button, or a field — first of the
  /// actions, where a reader looks for it.
  final Widget? search;

  /// The rest of the actions, after [search].
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(AppTokens.appBarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    title: title,
    leading: leading,
    actionsPadding: const EdgeInsetsDirectional.only(
      end: AppTokens.spaceMd - mastheadActionSlack,
    ),
    actions: [
      AppMastheadActionRow(
        // From hit area to hit area: each is hit this much beyond its
        // outline on either side.
        gap: AppTokens.mastheadGap - 2 * mastheadActionSlack,
        children: [
          for (final action in [?search, ...actions])
            AppMastheadAction(child: action),
        ],
      ),
    ],
  );
}

/// The navigation of a tablet or a desktop: the destinations with their
/// labels, the selected one on a yellow sticker, and a 2 px ink rule at the
/// rail's edge. It scrolls on a short window instead of overflowing. To a
/// screen reader each destination is a button, the selected one selected —
/// what [AppBottomBar]'s are.
///
/// The sticker is drawn with the selected destination's icon, from
/// [selectedIndex] itself — not by the rail's own indicator, which
/// animates on a controller of its own per destination: one left running
/// out on the web kept its sticker under a section that was no longer
/// selected, two sections marked at once (QA 2026-09-28 #5).
///
/// Which destination is selected and what a tap does belong to the router.
/// A [selectedIndex] outside [destinations] — a page that is none of them —
/// selects nothing.
class AppNavRail extends StatelessWidget {
  const new({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<AppDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  /// The sticker's size: the rail's own indicator's.
  static const _stickerSize = Size(56, 32);

  @override
  Widget build(BuildContext context) {
    final theme = NavigationRailTheme.of(context);
    Widget sticker(Widget icon) => Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        // As large as the rail's indicator was, and as little room taken:
        // the icon's.
        Positioned.fill(
          child: OverflowBox(
            minWidth: _stickerSize.width,
            maxWidth: _stickerSize.width,
            minHeight: _stickerSize.height,
            maxHeight: _stickerSize.height,
            child: DecoratedBox(
              key: const ValueKey('AppNavRail sticker'),
              decoration: ShapeDecoration(
                color: theme.indicatorColor,
                shape: theme.indicatorShape ?? const StadiumBorder(),
              ),
            ),
          ),
        ),
        icon,
      ],
    );
    return Row(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        NavigationRail(
          selectedIndex: _selectedIn(destinations, selectedIndex),
          onDestinationSelected: onDestinationSelected,
          scrollable: true,
          useIndicator: false,
          destinations: [
            for (final destination in destinations)
              NavigationRailDestination(
                icon: destination.icon,
                selectedIcon: sticker(destination.selectedIcon),
                // Merged into the destination's node, as the label is.
                label: Semantics(button: true, child: Text(destination.label)),
              ),
          ],
        ),
        VerticalDivider(
          width: AppTokens.borderWidth,
          thickness: AppTokens.borderWidth,
          color: AppColors.of(context).ink,
        ),
      ],
    );
  }
}

/// The navigation of a phone: a bottom bar under a 2 px ink rule, the
/// selected destination on a yellow sticker.
///
/// A [selectedIndex] outside [destinations] selects nothing.
class AppBottomBar extends StatelessWidget {
  const new({
    super.key,
    required this.destinations,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final List<AppDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final selected = _selectedIn(destinations, selectedIndex);
    final none = selected == null;
    Widget bar = NavigationBar(
      selectedIndex: selected ?? 0,
      onDestinationSelected: onDestinationSelected,
      destinations: [
        for (final destination in destinations)
          NavigationDestination(
            icon: destination.icon,
            selectedIcon: none ? destination.icon : destination.selectedIcon,
            label: destination.label,
          ),
      ],
    );
    if (none) {
      // NavigationBar always selects something; on a page that is none of
      // its destinations, draw the first one as unselected.
      final theme = NavigationBarTheme.of(context);
      final label = Theme.of(context).textTheme.labelMedium!
          .copyWith(color: colors.inkMuted);
      bar = NavigationBarTheme(
        data: theme.copyWith(
          indicatorColor: Colors.transparent,
          indicatorShape: const RoundedRectangleBorder(),
          iconTheme: WidgetStatePropertyAll(
            IconThemeData(color: colors.ink, size: 22),
          ),
          labelTextStyle: WidgetStatePropertyAll(label),
        ),
        child: bar,
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
        ),
      ),
      child: bar,
    );
  }
}

/// [index] when it is one of [destinations], `null` when it is none.
int? _selectedIn(List<AppDestination> destinations, int index) =>
    index >= 0 && index < destinations.length ? index : null;
