import 'package:flutter/widgets.dart';

/// Spacing, radii, lines, hard shadows, sizes and breakpoints. The only
/// numbers a screen may use.
///
/// Everything sits on a 4 px grid. Radii are small on purpose — this is
/// paper, not glass — and there are no pill shapes anywhere.
abstract final class AppTokens {
  // Spacing.

  static const double space2xs = 2;
  static const double spaceXs = 4;
  static const double spaceSm = 8;

  /// Between [spaceSm] and [spaceMd]: the padding of dense rows, chips and
  /// callouts.
  static const double spaceSmPlus = 12;
  static const double spaceMd = 16;
  static const double spaceLg = 24;
  static const double spaceXl = 32;
  static const double space2xl = 48;
  static const double space3xl = 64;
  static const double space4xl = 96;

  // Radii.

  /// Chips, stamps, inputs, tooltips, table frames.
  static const double radiusSm = 4;

  /// Buttons, cards, code blocks, dialogs.
  static const double radiusMd = 6;

  /// Sheets and toasts.
  static const double radiusLg = 10;

  // Lines.

  /// The ink outline of everything that has one.
  static const double borderWidth = 2;

  /// Rules between rows and inside tables.
  static const double hairline = 1;

  /// The keyboard focus ring.
  static const double focusWidth = 3;

  // Hard shadows: solid, unblurred, offset to the bottom right by this much.

  /// Selected chips, the status pill, small stickers.
  static const double shadowSm = 2;

  /// Buttons, cards, code blocks.
  static const double shadowMd = 4;

  /// Toasts, dialogs, menus, floating sheets.
  static const double shadowLg = 6;

  // Sizes.

  /// The smallest thing a finger or a pointer has to hit.
  static const double minTarget = 44;
  static const double iconSm = 16;
  static const double iconMd = 20;
  static const double iconLg = 24;
  static const double appBarHeight = 64;

  // The site's masthead (`AppMasthead`).

  /// How tall every action of the masthead is drawn — the search trigger, a
  /// button, the status pill, a chip — each a sheet with a [borderWidth] ink
  /// outline, [radiusSm] corners and a [shadowSm] hard shadow. It is hit
  /// [minTarget] tall.
  static const double mastheadActionHeight = 40;

  /// Between the search trigger and the actions, and between two actions:
  /// from one outline to the next.
  static const double mastheadGap = spaceSmPlus;

  // Breakpoints.

  /// Below this width the frame is a phone's: bottom navigation, one column.
  static const double compactBreakpoint = 640;

  /// From this width on the frame is a desktop's: a navigation rail, and
  /// content that stops growing at [contentMaxWidth]. A docs page shows its
  /// sidebar from here on.
  static const double expandedBreakpoint = 1024;

  /// From this width on a docs page shows its on-page table of contents as
  /// a third column.
  static const double wideBreakpoint = 1280;

  // Columns.

  /// Text columns are never wider than this.
  static const double contentMaxWidth = 880;

  /// The prose column of a docs page: about 75 characters of body text.
  static const double readingMaxWidth = 720;

  /// The landing page and other full-width pages stop growing here.
  static const double pageMaxWidth = 1200;

  /// The docs sidebar (the list of pages).
  static const double sidebarWidth = 272;

  /// The docs page's on-page table of contents.
  static const double tocWidth = 224;
  static const double sheetMaxWidth = 640;
  static const double dialogMaxWidth = 560;
  static const double toastWidth = 380;

  // The demo's window (`AppWindow`) and its chrome.

  /// The window's title bar: the app's name, its pills, the window buttons.
  /// It grows with the text size.
  static const double windowTitleBarHeight = 52;

  /// The window stops growing here and sits centered on a wider page.
  static const double windowMaxWidth = 1280;

  /// The window's sidebar (`AppSidebar`) open, with labels and badges.
  static const double windowSidebarWidth = 240;

  /// The window's sidebar collapsed to its icons: a rail.
  static const double windowRailWidth = 72;

  /// The window's bottom bar on a phone (`AppWindowBottomBar`), at least.
  static const double windowBottomBarHeight = 64;

  /// The tab strip (`AppTabStrip`); a tab in it is [minTarget] tall.
  static const double tabStripHeight = 48;

  /// The widest a tab grows; a longer label ends in an ellipsis.
  static const double tabMaxWidth = 240;
}

/// The three widths the app is designed for, from the window's width.
enum AppWindowSize {
  /// Phones: below [AppTokens.compactBreakpoint].
  compact,

  /// Tablets and narrow windows: up to [AppTokens.expandedBreakpoint].
  medium,

  /// Desktops.
  expanded;

  static AppWindowSize fromWidth(double width) {
    if (width < AppTokens.compactBreakpoint) return AppWindowSize.compact;
    if (width < AppTokens.expandedBreakpoint) return AppWindowSize.medium;
    return AppWindowSize.expanded;
  }

  /// The size class of the window this [context] is in.
  static AppWindowSize of(BuildContext context) =>
      fromWidth(MediaQuery.sizeOf(context).width);
}

/// Durations and curves. Motion is short and mechanical: things press,
/// slide and settle; nothing bounces, pulses or loops for decoration.
abstract final class AppMotion {
  /// Press and hover feedback.
  static const Duration fast = Duration(milliseconds: 90);

  /// A state that changes in place: a chip, an indicator, a disclosure.
  static const Duration base = Duration(milliseconds: 160);

  /// Something that enters or leaves: a panel, a page, a sheet.
  static const Duration slow = Duration(milliseconds: 240);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;
  static const Curve move = Curves.easeInOutCubic;

  /// How long something on its way — a list, a page, a sync, the work a
  /// button started — goes unshown: what arrives within it is simply there,
  /// with no indicator and no intermediate frame (DESIGN.md, "Transient
  /// states").
  static const Duration pendingDelay = Duration(milliseconds: 200);

  /// How long an indicator stays once it is shown — however soon what it
  /// waited for arrives — so that it never flickers.
  static const Duration pendingMinimum = Duration(milliseconds: 400);

  /// Whether the platform asked for reduced motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or no duration at all when reduced motion is on.
  static Duration duration(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}
