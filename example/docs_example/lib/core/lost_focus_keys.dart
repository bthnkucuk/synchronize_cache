import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keys the page answers while the keyboard's focus is nowhere.
///
/// A shortcut hears a key on its way up from the node with the focus. On
/// the web the focus is parked on the root scope whenever the page lost the
/// browser's focus — a click on an empty part of it, the element with the
/// focus removed together with a sheet — and then no shortcut hears
/// anything: ⌘K and the demo's Alt+W did nothing until the reader clicked a
/// control (QA 2026-09-28 F23, round 1 #3). The keys still reach the app —
/// the web engine listens on the window — so while the focus is lost
/// ([focusLost]) the first of [bindings] that accepts a key runs, as its
/// shortcut would have. With the focus anywhere real the shortcuts are the
/// ones that answer, and this does nothing.
final class LostFocusKeys extends StatefulWidget {
  const new({
    super.key,
    required this.bindings,
    required this.child,
    this.enabled,
  });

  /// What each key does while the focus is lost.
  final Map<ShortcutActivator, VoidCallback> bindings;

  /// Whether the bindings are this one's to answer now — a window the
  /// reader is not in answers nothing; `null`: always.
  final bool Function()? enabled;

  final Widget child;

  /// Whether the keyboard's focus is on no node a key can be handled on:
  /// none, the root scope, or the view's own scope, where Flutter parks it
  /// when the page loses the browser's focus.
  static bool get focusLost {
    final focus = FocusManager.instance.primaryFocus;
    final root = FocusManager.instance.rootScope;
    return focus == null ||
        focus == root ||
        (focus is FocusScopeNode && focus.parent == root);
  }

  @override
  State<LostFocusKeys> createState() => _LostFocusKeysState();
}

class _LostFocusKeysState extends State<LostFocusKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handle);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handle);
    super.dispose();
  }

  bool _handle(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted || !LostFocusKeys.focusLost) {
      return false;
    }
    if (widget.enabled?.call() == false) return false;
    for (final MapEntry(key: activator, value: run)
        in widget.bindings.entries) {
      if (activator.accepts(event, HardwareKeyboard.instance)) {
        run();
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
