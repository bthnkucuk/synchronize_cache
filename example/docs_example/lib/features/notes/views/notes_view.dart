import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/notes/cubit/notes_cubit.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/notes/views/note_delete_dialog_view.dart';
import 'package:docs_example/features/notes/views/note_detail_view.dart';
import 'package:docs_example/features/notes/views/note_new_sheet_view.dart';
import 'package:docs_example/features/notes/widgets/note_row.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/app/notes`: the notes — the demo's second synced kind.
final class NotesTab extends AppRoute with RequiresSignIn, DemoTab, RouteSeo {
  @override
  DemoSection get section => DemoSection.notes;

  @override
  Uri toUri() => appLocation(DemoRouteId.notes);

  @override
  String get title => 'Notes · Demo';

  @override
  String get description =>
      "The demo's notes: kept in the device's database, synced with the "
      "server, and found again with the device's own full-text search.";

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const NotesView();
}

/// The signed-in user's notes, pinned first, then the newest — the same
/// plumbing as the todos, and the difference is what happens when two
/// devices change the same note: notes merge by themselves, todos ask.
final class const NotesView({super.key}) extends StatelessWidget {
  /// Opens the sheet that makes a new note.
  static void newNote() => unawaited(DI.coordinator.push(NoteNewSheetRoute()));

  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<NotesCubit>(
      create: (_) => NotesCubit(session.notes),
      child: BlocSignalConsumer<NotesCubit, NotesState>(
        listenWhen: (previous, current) =>
            current.message != null && current.message != previous.message,
        listener: (context, state) {
          state.message?.showToast(context);
          context.read<NotesCubit>().clearMessage();
        },
        builder: (context, state) => Stack(
          children: [
            // Read from the device's database: within the design's delay
            // the list is simply there, and "No notes yet" is only ever
            // what the read found.
            Positioned.fill(
              child: LoadableView<List<Note>>(
                value: state.notes,
                label: 'Loading the notes',
                failed: (context, error) => AppEmptyState.error(
                  title: 'Could not load the notes',
                  message: '$error',
                ),
                loaded: (context, notes) => notes.isEmpty
                    ? AppEmptyState(
                        key: const ValueKey<Symbol>(#empty),
                        icon: LucideIcons.stickyNote,
                        title: 'No notes yet',
                        message:
                            'Notes are the second synced kind — add one and '
                            'watch it appear on the other device.',
                        action: FilledButton.icon(
                          onPressed: newNote,
                          icon: const Icon(LucideIcons.plus),
                          label: const Text('New note'),
                        ),
                      )
                    : _NoteList(
                        key: const ValueKey<Symbol>(#list),
                        notes: notes,
                        session: session,
                      ),
              ),
            ),
            const PositionedDirectional(
              end: AppTokens.spaceMd,
              bottom: AppTokens.spaceMd,
              child: FloatingActionButton.extended(
                heroTag: null,
                onPressed: newNote,
                icon: Icon(LucideIcons.plus),
                label: Text('New note'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoteList extends StatelessWidget {
  const new({super.key, required this.notes, required this.session});

  final List<Note> notes;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final list = context.read<NotesCubit>();
    return SuperListView.builder(
      padding: const .fromLTRB(
        AppTokens.spaceMd,
        AppTokens.spaceSm,
        AppTokens.spaceMd,
        AppTokens.space2xl + AppTokens.spaceXl,
      ),
      itemCount: notes.length + 2,
      // A row keeps its element — its focus — as rows arrive above it.
      findChildIndexCallback: (key) {
        if (key is! ValueKey<String>) return null;
        final index = notes.indexWhere((note) => note.id == key.value);
        return index < 0 ? null : index + 2;
      },
      itemBuilder: (context, index) {
        if (index == 0) {
          return const Padding(
            padding: .only(bottom: AppTokens.spaceSmPlus),
            child: AppCallout(
              tone: AppTone.info,
              child: Text(
                'Notes merge by themselves; todos ask you. Change the title '
                'here while another device changes the body, and both '
                'survive without a dialog — the sync log says which field '
                'came from where.',
              ),
            ),
          );
        }
        if (index == 1) {
          return AppSectionHeader(
            title: 'Notes',
            count: notes.length,
            dense: true,
          );
        }
        final note = notes[index - 2];
        return NoteRow(
          key: ValueKey(note.id),
          note: note,
          syncStates: session.sync.itemStates,
          onTogglePinned: () => unawaited(list.togglePinned(note)),
          onOpen: () => unawaited(DemoTabs.open(NoteDetailRoute(id: note.id))),
          onDelete: () => unawaited(
            DI.coordinator.push(NoteDeleteDialogRoute(id: note.id)),
          ),
        );
      },
    );
  }
}
