import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/components/masthead_action.dart';
import 'package:docs_example/design/src/components/menu.dart';
import 'package:docs_example/design/src/focus_traversal.dart';
import 'package:docs_example/design/src/tokens.dart';
import 'package:material_ui/material_ui.dart';

/// One destination of the app's navigation: what [AppNavRail] and
/// [AppBottomBar] show for it.
class AppDestination {
  const new({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    this.menu,
  });

  final String label;
  final Widget icon;
  final Widget selectedIcon;

  /// What a right-click, a long-press or the keyboard's menu key on the
  /// destination opens — an [AppMenu] next to it, its sheet on a phone —
  /// or nothing. A tap still selects it.
  final AppDestinationMenu? menu;
}

/// The menu of an [AppDestination]: its entries, built when it opens, and
/// the sheet route that shows them on a phone ([AppMenu.onSheet]).
@immutable
class AppDestinationMenu {
  const new({required this.entries, this.onSheet, this.label});

  final List<AppMenuEntry> Function() entries;
  final VoidCallback? onSheet;

  /// What the menu is called — to a screen reader, and as the long-press
  /// hint of the destination: "Devices".
  final String? label;
}

/// A destination's icon or label that opens the destination's menu on a
/// right-click or a long-press. Only the icon says so to a screen reader
/// ([semantics]), with a long-press and nothing else: the destination stays
/// one node — its name, its place, a tap and a long-press. The gesture
/// detector says nothing: its secondary tap made a tap action that did
/// nothing, beside the destination's own — a nameless button of its own
/// inside "App" (QA round 6, N42).
class _MenuTrigger extends StatelessWidget {
  const new({
    super.key,
    required this.onOpen,
    required this.semantics,
    required this.child,
  });

  final VoidCallback onOpen;
  final bool semantics;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    excludeFromSemantics: true,
    onSecondaryTapUp: (_) => onOpen(),
    onLongPress: onOpen,
    child: semantics ? Semantics(onLongPress: onOpen, child: child) : child,
  );
}

/// What the rail and the bottom bar share: one [AppMenu] for the menus of
/// their destinations, opened next to the destination it is the menu of.
mixin _DestinationMenus<W extends StatefulWidget> on State<W> {
  List<AppDestination> get destinations;

  final menu = AppMenuController();
  final Map<int, GlobalKey> _triggers = {};
  int? _open;

  /// The key of the trigger that locates the destination [index].
  GlobalKey triggerKey(int index) =>
      _triggers[index] ??= GlobalKey(debugLabel: 'destination menu $index');

  /// The focus of the destination [index]: its ink well's.
  FocusNode? focusOf(int index) {
    final context = _triggers[index]?.currentContext;
    return context == null ? null : Focus.maybeOf(context);
  }

  void openMenu(int index) {
    final focus = focusOf(index);
    final box = _triggers[index]?.currentContext?.findRenderObject();
    final at =
        focus?.rect ??
        (box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null);
    // Built again with the menu's name, in the frame the menu first shows:
    // read when the rail was built, the name was the closed state's — none
    // (QA round 6, N43).
    setState(() => _open = index);
    menu.open(at: at, returnFocus: focus);
  }

  /// The keyboard's menu key, or Shift+F10, on a destination with a menu.
  KeyEventResult onKey(FocusNode node, KeyEvent event) {
    if (!AppMenu.isMenuKey(event)) return KeyEventResult.ignored;
    for (final (index, destination) in destinations.indexed) {
      if (destination.menu == null) continue;
      if (focusOf(index)?.hasPrimaryFocus ?? false) {
        openMenu(index);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// [child], the destination [index]'s icon or label, as a trigger of its
  /// menu — [locates] says it is the one the menu opens next to.
  Widget trigger(
    int index,
    Widget child, {
    bool locates = false,
    bool semantics = false,
  }) {
    if (destinations[index].menu == null) return child;
    return _MenuTrigger(
      key: locates ? triggerKey(index) : null,
      onOpen: () => openMenu(index),
      semantics: semantics,
      child: child,
    );
  }

  /// [child] — the rail, the bar — with the one menu its destinations
  /// share.
  Widget withMenus(Widget child, {required AppMenuPlacement placement}) {
    if (!destinations.any((destination) => destination.menu != null)) {
      return child;
    }
    AppDestinationMenu? current() =>
        _open == null ? null : destinations[_open!].menu;
    return AppMenu(
      controller: menu,
      secondary: false,
      placement: placement,
      semanticLabel: current()?.label,
      entries: () => current()?.entries() ?? const [],
      onSheet: () => current()?.onSheet?.call(),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: onKey,
        child: child,
      ),
    );
  }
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

  // The frame's first region for the keyboard.
  @override
  Widget build(BuildContext context) =>
      AppFocusRegion(region: AppFrameRegion.masthead, child: _bar);

  Widget get _bar => AppBar(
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
class AppNavRail extends StatefulWidget {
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
  State<AppNavRail> createState() => _AppNavRailState();
}

/// A destination with a menu ([AppDestination.menu]) opens it next to
/// itself — a right-click, a long-press, the menu key — as an [AppMenu].
class _AppNavRailState extends State<AppNavRail>
    with _DestinationMenus<AppNavRail> {
  @override
  List<AppDestination> get destinations => widget.destinations;

  @override
  Widget build(BuildContext context) {
    final destinations = widget.destinations;
    final selectedIndex = widget.selectedIndex;
    final onDestinationSelected = widget.onDestinationSelected;
    const stickerSize = AppNavRail._stickerSize;
    final theme = NavigationRailTheme.of(context);
    Widget sticker(Widget icon) => Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        // As large as the rail's indicator was, and as little room taken:
        // the icon's.
        Positioned.fill(
          child: OverflowBox(
            minWidth: stickerSize.width,
            maxWidth: stickerSize.width,
            minHeight: stickerSize.height,
            maxHeight: stickerSize.height,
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
    final rail = withMenus(
      placement: AppMenuPlacement.end,
      Row(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          NavigationRail(
            selectedIndex: _selectedIn(destinations, selectedIndex),
            onDestinationSelected: onDestinationSelected,
            scrollable: true,
            useIndicator: false,
            destinations: [
              for (final (index, destination) in destinations.indexed)
                NavigationRailDestination(
                  icon: trigger(index, destination.icon, semantics: true),
                  selectedIcon: trigger(
                    index,
                    sticker(destination.selectedIcon),
                    semantics: true,
                  ),
                  // Merged into the destination's node, as the label is.
                  label: trigger(
                    index,
                    Semantics(button: true, child: Text(destination.label)),
                    locates: true,
                  ),
                ),
            ],
          ),
          VerticalDivider(
            width: AppTokens.borderWidth,
            thickness: AppTokens.borderWidth,
            color: AppColors.of(context).ink,
          ),
        ],
      ),
    );
    return AppFocusRegion(region: AppFrameRegion.rail, child: rail);
  }
}

/// The navigation of a phone: a bottom bar under a 2 px ink rule, the
/// selected destination on a yellow sticker.
///
/// A [selectedIndex] outside [destinations] selects nothing.
class AppBottomBar extends StatefulWidget {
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
  State<AppBottomBar> createState() => _AppBottomBarState();
}

/// A destination with a menu ([AppDestination.menu]) opens it on a
/// long-press — on a phone, as its sheet ([AppMenu.onSheet]).
class _AppBottomBarState extends State<AppBottomBar>
    with _DestinationMenus<AppBottomBar> {
  @override
  List<AppDestination> get destinations => widget.destinations;

  @override
  Widget build(BuildContext context) {
    final destinations = widget.destinations;
    final selectedIndex = widget.selectedIndex;
    final onDestinationSelected = widget.onDestinationSelected;
    final colors = AppColors.of(context);
    final selected = _selectedIn(destinations, selectedIndex);
    final none = selected == null;
    Widget bar = NavigationBar(
      selectedIndex: selected ?? 0,
      onDestinationSelected: onDestinationSelected,
      destinations: [
        for (final (index, destination) in destinations.indexed)
          NavigationDestination(
            icon: trigger(
              index,
              destination.icon,
              locates: true,
              semantics: true,
            ),
            selectedIcon: trigger(
              index,
              none ? destination.icon : destination.selectedIcon,
              semantics: true,
            ),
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
    bar = withMenus(
      placement: AppMenuPlacement.below,
      DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.ink, width: AppTokens.borderWidth),
          ),
        ),
        child: bar,
      ),
    );
    return AppFocusRegion(region: AppFrameRegion.bottomBar, child: bar);
  }
}

/// [index] when it is one of [destinations], `null` when it is none.
int? _selectedIn(List<AppDestination> destinations, int index) =>
    index >= 0 && index < destinations.length ? index : null;
