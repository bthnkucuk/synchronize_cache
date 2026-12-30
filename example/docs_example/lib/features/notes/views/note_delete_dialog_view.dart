import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/notes/:id/delete`: "Delete this note?" — a dialog route over the
/// window. It deletes the note itself once it is closed, closes the note's
/// tab, and pops `true`.
final class NoteDeleteDialogRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteDialog {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  String get dialogName => 'NoteDeleteDialog';

  /// Opened by its URL, over the note's tab.
  @override
  AppRoute get parent => NoteDetailRoute(id: id);

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() =>
      appLocation(DemoRouteId.noteDelete, pathParameters: {'id': id});

  /// Closes the dialog, then deletes the note here and closes its tab.
  Future<void> confirm(AppCoordinator coordinator, DemoWindow window) async {
    final notes = window.session.value.session?.notes;
    await coordinator.module.windows.run(window, () => coordinator.pop(true));
    final note = await notes?.getById(id);
    if (notes == null || note == null) return;
    try {
      await notes.delete(note);
    } on Object catch (error) {
      window.messages.send(
        ItemFailedMessage('Deleting “${note.title}”', error),
      );
      return;
    }
    final tab = NoteDetailRoute(id: id);
    window.drafts.discard(tab.tabId);
    await DemoTabs.closeNow(tab, window: window);
    window.messages.send(ItemDeletedMessage(note.title));
  }

  /// Closes the dialog: the note stays.
  Future<void> cancel(AppCoordinator coordinator) => coordinator.pop(false);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      NoteDeleteDialogView(route: this);
}

/// What deleting a note does, and the choice.
final class NoteDeleteDialogView extends StatelessWidget {
  const new({super.key, required this.route});

  final NoteDeleteDialogRoute route;

  @override
  Widget build(BuildContext context) {
    final notes = DeviceScope.of(context).session.value.session?.notes;
    return StreamBuilder<Note?>(
      stream: notes?.watchById(route.id),
      builder: (context, snapshot) {
        final title = snapshot.data?.title;
        return AlertDialog(
          title: Text(title == null ? 'Delete this note?' : 'Delete “$title”?'),
          content: const Text(
            'It is deleted on this device at once, and on the server at the '
            'next sync.',
          ),
          actions: [
            TextButton(
              onPressed: () => unawaited(route.cancel(DI.coordinator)),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: AppButtonStyles.danger(context),
              onPressed: () => unawaited(
                route.confirm(DI.coordinator, DeviceScope.read(context)),
              ),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }
}
