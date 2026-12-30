import 'package:docs_example/design/design.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

/// Dismisses every tooltip that shows when [coordinator] commits a
/// navigation — a sheet or a dialog opens or closes, the tab changes, a
/// window takes the focus or closes: what a tooltip was about has moved,
/// or is covered.
///
/// A hovered tooltip goes by itself when the pointer leaves its widget.
/// With the accessibility tree on, the browser's elements take the pointer
/// and the leave never reaches the app: a "Delete" stayed behind the Edit
/// sheet's barrier, a chip's tooltip over another tab after a tab change
/// (QA round 3's N25). A maximize, which is no navigation, dismisses them
/// where it happens.
void dismissTooltipsOnNavigation(Coordinator coordinator) {
  int? seen;
  coordinator.addListener(() {
    final commit = coordinator.lastNavigationCommit;
    if (commit == null || commit.revision == seen) return;
    seen = commit.revision;
    // The app's tooltips are the design's; Flutter's own (a segmented
    // button's, which Flutter builds) as well.
    AppTooltip.dismissAll();
    Tooltip.dismissAllToolTips();
  });
}
