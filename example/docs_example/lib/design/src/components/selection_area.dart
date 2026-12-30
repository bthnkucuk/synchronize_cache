import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Text a reader can select — a docs page, a code block, a log line — that
/// is no stop of the keyboard's Tab.
///
/// Flutter's [SelectionArea] takes the focus for its selection with a node
/// of its own that Tab stops on, and leaves it out of the semantics tree:
/// with the accessibility tree on, Tab landed on nothing a screen reader
/// could say, and the browser's focus stayed behind (QA round 6's tree
/// check — the docs page, every code block, the log line's sheet). Here its
/// focus node skips traversal: a pointer that selects still gives it the
/// keyboard, so the selection's shortcuts (select all, copy) work as they
/// did, and Tab passes it by.
///
/// On the web the area lays a platform view under its text — an HTML
/// element that gives a right-click on a selection the browser's own
/// context menu — and Flutter wraps a platform view in a focus node of its
/// own, which Tab stopped on: an element with no name and nothing drawn,
/// the first stop of every docs page and one before every code block of
/// the home page (QA round 7, N46). It appears a few frames after the area
/// is built, under the area's own node; the area takes every node of a
/// platform view under it out of the Tab order as it appears. The context
/// menu stays: a right-click still reaches the element.
class AppSelectionArea extends StatefulWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  State<AppSelectionArea> createState() => _AppSelectionAreaState();
}

class _AppSelectionAreaState extends State<AppSelectionArea> {
  final _focus = FocusNode(debugLabel: 'AppSelectionArea', skipTraversal: true);

  /// How many frames after a build the area looks for a platform view: it
  /// is there in one or two, once its element is made.
  static const _patience = 60;

  /// The frames the area still looks in; `0` while it does not.
  int _framesLeft = 0;

  /// The nodes under the area when it last looked, and the ones it looked
  /// at.
  Iterable<FocusNode>? _looked;
  final _seen = Expando<bool>();

  /// Whether a platform view's node was found under the area.
  bool _found = false;

  @override
  void dispose() {
    _framesLeft = 0;
    _focus.dispose();
    super.dispose();
  }

  void _watch() {
    final idle = _framesLeft == 0;
    _framesLeft = _patience;
    if (idle) SchedulerBinding.instance.addPostFrameCallback(_look);
  }

  void _look(Duration _) {
    if (!mounted || _framesLeft == 0) return;
    _skipPlatformViews();
    _framesLeft = _found ? 0 : _framesLeft - 1;
    if (_framesLeft > 0) SchedulerBinding.instance.addPostFrameCallback(_look);
  }

  /// Takes the node of every platform view under the area out of the Tab
  /// order — once per node, and only when the nodes under it changed.
  void _skipPlatformViews() {
    final nodes = _focus.descendants;
    if (identical(nodes, _looked)) return;
    _looked = nodes;
    for (final node in nodes) {
      final nodeContext = node.context;
      if ((_seen[node] ?? false) ||
          nodeContext == null ||
          !nodeContext.mounted) {
        continue;
      }
      _seen[node] = true;
      if (_inPlatformView(nodeContext)) {
        node.skipTraversal = true;
        _found = true;
      }
    }
  }

  /// Whether the widget of [nodeContext] is under a [PlatformViewLink],
  /// between it and the area.
  bool _inPlatformView(BuildContext nodeContext) {
    var inside = false;
    nodeContext.visitAncestorElements((element) {
      if (element.widget is PlatformViewLink) {
        inside = true;
        return false;
      }
      return element != context;
    });
    return inside;
  }

  @override
  Widget build(BuildContext context) {
    _watch();
    return SelectionArea(focusNode: _focus, child: widget.child);
  }
}
