import 'package:flutter/material.dart';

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
class AppSelectionArea extends StatefulWidget {
  const new({super.key, required this.child});

  final Widget child;

  @override
  State<AppSelectionArea> createState() => _AppSelectionAreaState();
}

class _AppSelectionAreaState extends State<AppSelectionArea> {
  final _focus = FocusNode(debugLabel: 'AppSelectionArea', skipTraversal: true);

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionArea(focusNode: _focus, child: widget.child);
}
