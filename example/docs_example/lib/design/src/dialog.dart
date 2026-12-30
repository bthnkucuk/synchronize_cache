import 'package:docs_example/design/src/colors.dart';
import 'package:docs_example/design/src/focus_return.dart';
import 'package:docs_example/design/src/focus_trap.dart';
import 'package:docs_example/design/src/over_page.dart';
import 'package:material_ui/material_ui.dart';

/// Dialogs: a decision — "Discard this change?", "Forget alice on this
/// device?" — over the page that asked.
///
/// A dialog is a place, as a sheet is: a ROUTE with a path
/// (`/app/users/:id/forget`), which the router presents through [page] —
/// with zenrouter, `StackTransition.custom(builder: …, pageBuilder:
/// (context, key, child) => AppDialog.page(key: key, child: child))` on a
/// route that mixes in `RouteTransition`. Back closes it, a refresh brings it
/// back over its page, a link opens it; nothing opens one imperatively.
///
/// Its content is an `AlertDialog`, which the theme draws as the design's
/// dialog: a sheet of paper, 2 px ink outline, 6 px shadow, radius 6, at most
/// 560 wide — the title, one or two sentences, the way back and then the main
/// action. Keep dialogs for confirmations; anything with fields is a sheet.
abstract final class AppDialog {
  /// The page of a dialog route. [key] is the route's key; [child] the
  /// dialog, an `AlertDialog`. A dialog that is not [dismissible] ignores
  /// the barrier and the back gesture: its content has to offer the way out.
  static Page<T> page<T>({
    required LocalKey key,
    required Widget child,
    bool dismissible = true,
    String? name,
    String? restorationId,
  }) => AppDialogPage<T>(
    key: key,
    dismissible: dismissible,
    name: name,
    restorationId: restorationId,
    child: child,
  );
}

/// A dialog route as a [Page], for a navigator driven by a router: Flutter's
/// [DialogRoute] over the design's scrim. Build it with [AppDialog.page] —
/// ire's `DialogPageX`. While it is on top it keeps the keyboard — the
/// focus is in it from its first frame, Tab goes round inside it, Esc
/// closes it ([AppRouteFocusTrap]); once it has closed, the keyboard's focus
/// is back where it was when it opened ([AppFocusReturn]); while it closes,
/// a toast waits ([AppOverPage]).
class AppDialogPage<T> extends Page<T> {
  const new({
    required this.child,
    super.key,
    this.dismissible = true,
    super.name,
    super.arguments,
    super.restorationId,
  });

  /// The dialog.
  final Widget child;

  /// Whether a tap on the barrier or the back gesture closes it.
  final bool dismissible;

  @override
  Route<T> createRoute(BuildContext context) => _AppDialogRoute<T>(
    context: context,
    settings: this,
    barrierDismissible: dismissible,
    barrierColor: AppColors.of(context).scrim,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    content: dismissible ? child : PopScope<T>(canPop: false, child: child),
  );
}

class _AppDialogRoute<T> extends DialogRoute<T>
    with AppFocusReturn<T>, AppOverPage<T> {
  new({
    required super.context,
    required Widget content,
    super.settings,
    super.barrierDismissible,
    super.barrierColor,
    super.barrierLabel,
  }) : super(builder: (_) => content);

  /// The dialog in the focus trap: the keyboard stays in it while it is on
  /// top ([AppRouteFocusTrap]).
  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => AppRouteFocusTrap(
    route: this,
    debugLabel: settings.name ?? 'AppDialog',
    child: super.buildPage(context, animation, secondaryAnimation),
  );
}
