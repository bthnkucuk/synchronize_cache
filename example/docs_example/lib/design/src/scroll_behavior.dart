import 'package:flutter/material.dart';

/// Scrollbars everywhere: on every platform and in both directions, drawn
/// by the theme's `ScrollbarThemeData` (always visible on desktops, while
/// scrolling on phones).
///
/// Material's own behavior shows them on desktops and only vertically; a
/// docs site read with a mouse needs to show that a code block scrolls
/// sideways. Physics are Material's, unchanged, which is what
/// `stupid_simple_sheet` relies on for its scroll-to-drag hand-off.
///
/// The app root sets it: `MaterialApp(scrollBehavior: const
/// AppScrollBehavior())`.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => Scrollbar(controller: details.controller, child: child);
}
