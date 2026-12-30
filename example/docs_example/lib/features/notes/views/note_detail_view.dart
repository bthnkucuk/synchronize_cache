import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/loadable_view.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/demo/widgets/demo_page_header.dart';
import 'package:docs_example/features/notes/cubit/note_cubit.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/notes/views/note_delete_dialog_view.dart';
import 'package:docs_example/features/notes/views/note_edit_sheet_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/widgets/sync_state_chip.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_sliver_list/super_sliver_list.dart';

/// `/app/notes/:id`: one note, in a tab of its own in the demo's window.
final class NoteDetailRoute extends AppRoute
    with RequiresSignIn, DemoTab, DemoItemTab, RouteSeo {
  new({required this.id});

  final String id;

  @override
  List<Object?> get props => [id];

  @override
  DemoSection get section => DemoSection.notes;

  @override
  IconData get tabIcon => LucideIcons.notebookPen;

  @override
  String get tabLabel => 'Note';

  @override
  Stream<String?> watchLabel(Session session) =>
      session.notes.watchById(id).map((note) => note?.title);

  @override
  Uri get closeLocation =>
      appLocation(DemoRouteId.noteClose, pathParameters: {'id': id});

  @override
  Uri toUri() => appLocation(DemoRouteId.note, pathParameters: {'id': id});

  @override
  String get title => 'Note · Demo';

  @override
  String get description =>
      "A note of the demo, read from the device's database and synced "
      'with the server: edit it offline, and its changes wait in the '
      'outbox.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      NoteDetailView(id: id);
}

/// One note: its body, pinned or not, where it stands with the server, and
/// the text of its attachment — the document that never travelled with the
/// note: the sync carried its address, and it is downloaded here the way
/// the search engine downloads it to index it.
final class NoteDetailView extends StatelessWidget {
  const new({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<NoteCubit>(
      create: (_) =>
          NoteCubit(session.notes, id: id, downloads: session.downloads),
      child: BlocSignalConsumer<NoteCubit, NoteState>(
        listenWhen: (previous, current) =>
            current.message != null && current.message != previous.message,
        listener: (context, state) {
          state.message?.showToast(context);
          context.read<NoteCubit>().clearMessage();
        },
        builder: (context, state) => LoadableView<Note?>(
          value: state.note,
          label: 'Loading the note',
          failed: (context, error) => AppEmptyState.error(
            title: 'Could not read this note',
            message: '$error',
          ),
          loaded: (context, note) => note == null
              ? _Gone(key: const ValueKey<Symbol>(#gone), id: id)
              : _NotePage(
                  key: const ValueKey<Symbol>(#note),
                  note: note,
                  attachment: state.attachment,
                  session: session,
                ),
        ),
      ),
    );
  }
}

class _Gone extends StatelessWidget {
  const new({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .stretch,
    children: [
      const DemoPageHeader(title: 'Note', section: DemoSection.notes),
      Expanded(
        child: AppEmptyState(
          icon: LucideIcons.searchX,
          title: 'This note is not on this device',
          message:
              'It was deleted, or it never reached this device. A sync '
              'brings what the server has.',
          action: OutlinedButton(
            onPressed: () => unawaited(DemoTabs.close(NoteDetailRoute(id: id))),
            child: const Text('Close tab'),
          ),
        ),
      ),
    ],
  );
}

class _NotePage extends StatelessWidget {
  const new({
    super.key,
    required this.note,
    required this.attachment,
    required this.session,
  });

  final Note note;
  final Loadable<String>? attachment;
  final Session session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final body = note.body;
    final cubit = context.read<NoteCubit>();
    final coordinator = DI.coordinator;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        DemoPageHeader(
          title: note.title,
          section: DemoSection.notes,
          actions: [
            AppIconButton(
              tooltip: note.pinned ? 'Unpin' : 'Pin',
              icon: Icon(note.pinned ? LucideIcons.pinOff : LucideIcons.pin),
              onPressed: () => unawaited(cubit.togglePinned(note)),
            ),
            AppIconButton(
              tooltip: 'Edit',
              icon: const Icon(LucideIcons.pencil),
              onPressed: () =>
                  unawaited(coordinator.push(NoteEditSheetRoute(id: note.id))),
            ),
            AppIconButton(
              tooltip: 'Delete',
              icon: const Icon(LucideIcons.trash2),
              onPressed: () => unawaited(
                coordinator.push(NoteDeleteDialogRoute(id: note.id)),
              ),
            ),
          ],
        ),
        Expanded(
          child: SuperListView(
            padding: const .fromLTRB(
              AppTokens.spaceMd,
              AppTokens.spaceMd,
              AppTokens.spaceMd,
              AppTokens.spaceLg,
            ),
            children: [
              Wrap(
                spacing: AppTokens.spaceSm,
                runSpacing: AppTokens.spaceSm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SyncStateChip(
                    store: session.sync.itemStates,
                    kind: 'notes',
                    id: note.id,
                    dense: false,
                  ),
                  if (note.pinned)
                    const AppStamp('Pinned', tone: AppTone.accent),
                ],
              ),
              const SizedBox(height: AppTokens.spaceMd),
              SelectableText(
                body == null || body.isEmpty ? 'No body.' : body,
                style: body == null || body.isEmpty
                    ? theme.textTheme.bodyLarge?.copyWith(
                        color: colors.inkMuted,
                      )
                    : AppTypography.of(context).prose,
              ),
              const SizedBox(height: AppTokens.spaceLg),
              _Attachment(note: note, attachment: attachment),
            ],
          ),
        ),
      ],
    );
  }
}

/// The attachment of a note: none, its text being downloaded, the text,
/// or why it could not be — the note stays searchable by its title either
/// way.
///
/// The download is a transient state ([AppPending]): a text that arrives
/// within the design's delay is simply there, and "Downloading its text…"
/// is only said for one that takes longer; the callout's height follows
/// what it holds ([AppAnimatedBody]).
class _Attachment extends StatelessWidget {
  const new({required this.note, required this.attachment});

  final Note note;
  final Loadable<String>? attachment;

  @override
  Widget build(BuildContext context) {
    final retry = OutlinedButton.icon(
      onPressed: () =>
          unawaited(context.read<NoteCubit>().downloadAttachment()),
      icon: const Icon(LucideIcons.rotateCw),
      label: const Text('Download again'),
    );
    final attachment = this.attachment;
    return AppAnimatedBody(
      child: AppPending(
        pending: attachment is Loading,
        placeholder: const AppCallout(
          tone: AppTone.info,
          icon: LucideIcons.paperclip,
          title: 'Attachment',
          child: Text('Downloading its text…'),
        ),
        builder: (context) => _of(context, attachment, retry),
      ),
    );
  }

  Widget _of(BuildContext context, Loadable<String>? attachment, Widget retry) {
    return switch (attachment) {
      null => const AppCallout(
        key: ValueKey<Symbol>(#none),
        icon: LucideIcons.paperclip,
        title: 'No attachment',
        child: Text(
          "The Search lab's attachment card puts a document behind a note: "
          'only its address syncs, and the text is downloaded — by this '
          'page, and by the search engine to index it.',
        ),
      ),
      // Never built: the placeholder stands for it.
      Loading() => const SizedBox.shrink(),
      Loaded(value: final text) => AppCallout(
        key: const ValueKey<Symbol>(#text),
        tone: AppTone.info,
        icon: LucideIcons.paperclip,
        title: 'Attachment',
        child: Column(
          crossAxisAlignment: .start,
          children: [
            SelectableText(text.isEmpty ? '(empty)' : text),
            const SizedBox(height: AppTokens.spaceSm),
            Text(
              'This text never travelled with the note: the sync carried '
              'its address (${note.attachmentUrl}).',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      LoadFailed(:final error) => AppCallout(
        key: const ValueKey<Symbol>(#failed),
        tone: AppTone.caution,
        icon: LucideIcons.paperclip,
        title: 'The attachment could not be downloaded',
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Text('$error'),
            const SizedBox(height: AppTokens.spaceSm),
            retry,
          ],
        ),
      ),
    };
  }
}
