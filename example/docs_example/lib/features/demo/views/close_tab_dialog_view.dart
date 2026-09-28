import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:flutter/material.dart';

/// `/app/todos/:id/close`, `/app/notes/:id/close`: "Close this tab?" — the
/// question a tab with unsaved edits asks before it closes, as a dialog
/// route over the window. It pops `true` when the tab was closed — its
/// edits thrown away — and `false` when it stays.
///
/// It closes the tab itself: opened by its URL, nobody waits for the
/// answer.
final class CloseTabDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  new({required this.tab});

  /// The tab that asks: an item tab that can hold unsaved edits — a todo,
  /// a note ([DemoItemTab.closeLocation]).
  final DemoItemTab tab;

  @override
  List<Object?> get props => [tab];

  @override
  String get dialogName => 'CloseTabDialog';

  /// Opened by its URL, it asks over the tab it is about.
  @override
  AppRoute get parent => tab;

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => tab.closeLocation!;

  /// The tab's title, as its unsaved edits have it.
  String get label => DI.drafts.of(tab.tabId)?.label ?? 'this tab';

  /// Closes the dialog and the tab, and throws the edits away — in one
  /// step of the history.
  Future<void> confirm(AppCoordinator coordinator) =>
      coordinator.runNavigationTransaction(() async {
        await coordinator.pop(true);
        DI.drafts.discard(tab.tabId);
        coordinator.module.demoTabs.close(tab);
      }, historyIntent: .replace);

  /// Closes the dialog: the tab and its edits stay.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      CloseTabDialogView(route: this);
}

/// What closing a tab with unsaved edits loses, and the choice.
final class CloseTabDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final CloseTabDialogRoute route;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Close “${route.label}”?'),
    content: const Text(
      'The changes you have not saved in this tab are thrown away. What was '
      'saved stays, on this device and in the outbox.',
    ),
    actions: [
      TextButton(
        onPressed: () => unawaited(route.cancel(DI.coordinator)),
        child: const Text('Keep editing'),
      ),
      FilledButton(
        style: AppButtonStyles.danger(context),
        onPressed: () => unawaited(route.confirm(DI.coordinator)),
        child: const Text('Close tab'),
      ),
    ],
  );
}
