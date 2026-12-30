import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/notes/cubit/note_form_cubit.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/widgets/note_form.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:material_ui/material_ui.dart';

/// `/app/notes/:id/edit`: the edit of a note — a sheet over the window,
/// from the note's tab. An edit left unsaved stays with the tab.
final class NoteEditSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  String get sheetName => 'NoteEditSheet';

  /// Opened by its URL, over the note's tab.
  @override
  AppRoute get parent => NoteDetailRoute(id: id);

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.noteEdit, pathParameters: {'id': id});

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final window = DeviceScope.of(context);
    final session = window.session.value.session;
    if (session == null) return const SizedBox.shrink();
    return StreamBuilder<Note?>(
      stream: session.notes.watchById(id),
      builder: (context, snapshot) {
        final note = snapshot.data;
        final here =
            note != null &&
            note.deletedAt == null &&
            note.deletedAtLocal == null;
        // Read from the device's database: within the design's delay the
        // form is simply there.
        return AppPending(
          pending: !here && snapshot.connectionState == ConnectionState.waiting,
          label: 'Loading the note',
          builder: (context) => here
              ? BlocSignalProvider<NoteFormCubit>(
                  key: ValueKey(id),
                  // Made once, with the note as it was when the sheet
                  // opened.
                  create: (_) => NoteFormCubit(
                    notes: session.notes,
                    note: note,
                    drafts: window.drafts,
                    tabId: NoteDetailRoute(id: id).tabId,
                  ),
                  child: const NoteFormSheet(),
                )
              : AppSheetLayout(
                  key: const ValueKey<Symbol>(#gone),
                  title: 'Edit note',
                  body: const Text(
                    'This note is not on this device any more: it was '
                    'deleted, here or elsewhere.',
                  ),
                  actions: [
                    FilledButton(
                      onPressed: () => unawaited(DI.coordinator.pop()),
                      child: const Text('Close'),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
