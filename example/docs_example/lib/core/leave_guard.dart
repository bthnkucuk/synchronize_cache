import 'package:docs_example/core/leave_guard_attach.dart';

/// Asks before the page goes — a refresh, a closed browser tab, a link away
/// — while something would be lost: an edit of a demo tab that is not saved
/// yet ([unsaved]).
///
/// Closing a tab of the demo's window asks already (`CloseTabDialogRoute`);
/// the browser's own ways out did not, and a draft lives in memory only.
/// A browser asks with its own words — a page may only say that it wants
/// to ask (`beforeunload`).
///
/// [attach] hands the question to the platform and returns what stops it;
/// [LeaveGuard.ofPlatform] is the browser's `beforeunload` on the web and
/// nothing elsewhere, where a page is not left that way.
final class LeaveGuard {
  new({
    required bool Function() unsaved,
    required void Function() Function(bool Function() ask) attach,
  }) : _detach = attach(unsaved);

  /// The platform's own: `beforeunload` in a browser.
  factory ofPlatform({required bool Function() unsaved}) =>
      LeaveGuard(unsaved: unsaved, attach: attachLeaveQuestion);

  final void Function() _detach;

  /// Stops asking.
  void dispose() => _detach();
}
