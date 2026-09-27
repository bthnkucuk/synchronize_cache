import 'package:docs_example/config/router/app_route.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// The branches of an indexed path, one on screen — what zenrouter builds
/// for a `BranchedStackPath` (`IndexedStackPathBuilder`), with the tickers
/// of every branch but the active one muted.
///
/// zenrouter keeps every branch alive in an [IndexedStack], so a section
/// keeps its stack, its scroll positions and what was typed while another
/// is on screen. Flutter's [IndexedStack] stops painting, hit-testing and
/// focusing a hidden child, but not its tickers: the landing page's sync
/// diagrams would go on asking for a frame at every vsync — and the app
/// would build, lay out and paint one — while the reader is in the docs.
/// Here each branch sits in a [TickerMode] that is on only while the branch
/// is the active one: its animations pause where they are and resume when
/// it comes back.
///
/// The site's shell builds its sections with it (`SiteShellLayout`). Any
/// other [IndexedStack] of routes — the demo's tabs — wants the same.
final class BranchStack extends StatefulWidget {
  const new({super.key, required this.path, required this.coordinator});

  /// The branches, and which one is on screen.
  final IndexedStackPath<AppRoute> path;

  /// What builds each branch's route.
  final BaseCoordinator<AppRoute> coordinator;

  @override
  State<BranchStack> createState() => _BranchStackState();
}

class _BranchStackState extends State<BranchStack> {
  /// Each branch's subtree, built once, as zenrouter builds them: a switch
  /// only changes which one is shown, and which one's tickers run.
  List<Widget>? _branches;

  @override
  void didUpdateWidget(BranchStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.path, widget.path)) _branches = null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.path,
    builder: (context, _) {
      final branches = _branches ??= [
        for (final route in widget.path.stack)
          route.build(widget.coordinator, context),
      ];
      final active = widget.path.activeIndex;
      return IndexedStack(
        index: active,
        children: [
          for (final (index, branch) in branches.indexed)
            TickerMode(enabled: index == active, child: branch),
        ],
      );
    },
  );
}
