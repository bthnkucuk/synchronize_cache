import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/loadable.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/search/data/attachment_text.dart';
import 'package:docs_example/features/todos/failures/todo_message.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// One note, as it changes — `null` once there is none — with the text of
/// its attachment, when it has one.
@immutable
final class NoteState {
  const new({this.note = const Loading(), this.attachment, this.message});

  final Loadable<Note?> note;

  /// The attachment's text, downloaded; `null` while the note has none.
  final Loadable<String>? attachment;

  /// How the last action went, when it needs saying.
  final Message? message;

  NoteState copyWith({
    Loadable<Note?>? note,
    Loadable<String>? attachment,
    Message? message,
  }) => NoteState(
    note: note ?? this.note,
    attachment: attachment ?? this.attachment,
    message: message,
  );

  @override
  bool operator ==(Object other) =>
      other is NoteState &&
      other.note == note &&
      other.attachment == attachment &&
      other.message == message;

  @override
  int get hashCode => Object.hash(note, attachment, message);
}

/// The note of a tab — `/app/notes/:id` — as it changes, and the text of
/// its attachment.
///
/// Only the attachment's address travels with the note; the text is on the
/// server, behind the user's token. It is downloaded here the way the
/// search engine downloads it to index it ([attachmentText]), through the
/// session's client — the device's network switch applies — and again when
/// the address changes or the reader asks.
final class NoteCubit extends CubitSignal<NoteState> {
  new(this._notes, {required this.id, required this._downloads})
    : super(
        initialState: const NoteState(),
        options: const SignalOptions(name: 'NoteCubit'),
      ) {
    _watch = _notes
        .watchById(id)
        .listen(
          _followAndEmit,
          onError: (Object error) =>
              _emitState(value.copyWith(note: LoadFailed(error))),
        );
  }

  final NoteRepository _notes;
  final http.Client _downloads;
  final String id;
  late final StreamSubscription<Note?> _watch;
  String? _attachmentUrl;

  void _followAndEmit(Note? stored) {
    final note =
        stored == null ||
            stored.deletedAt != null ||
            stored.deletedAtLocal != null
        ? null
        : stored;
    final url = note?.attachmentUrl;
    final changed = url != _attachmentUrl;
    _attachmentUrl = url;
    if (url == null || url.isEmpty) {
      _emitState(NoteState(note: Loaded(note), message: value.message));
      return;
    }
    _emitState(
      value.copyWith(
        note: Loaded(note),
        attachment: changed ? const Loading() : null,
        message: value.message,
      ),
    );
    if (changed) unawaited(downloadAttachment());
  }

  /// Downloads the attachment's text — again, when the reader asks.
  Future<void> downloadAttachment() async {
    final note = switch (value.note) {
      Loaded(value: final note?) => note,
      _ => null,
    };
    if (note == null || note.attachmentUrl == null) return;
    final url = note.attachmentUrl;
    _emitState(
      value.copyWith(attachment: const Loading(), message: value.message),
    );
    try {
      final text = await attachmentText(note, client: _downloads);
      if (url == _attachmentUrl) {
        _emitState(
          value.copyWith(attachment: Loaded(text), message: value.message),
        );
      }
    } on Object catch (error) {
      if (url == _attachmentUrl) {
        _emitState(
          value.copyWith(attachment: LoadFailed(error), message: value.message),
        );
      }
    }
  }

  /// Pins the note, or unpins it.
  Future<void> togglePinned(Note note) async {
    try {
      await _notes.togglePinned(note);
    } on Object catch (error) {
      _emitState(
        value.copyWith(
          message: ItemFailedMessage(
            '${note.pinned ? 'Unpinning' : 'Pinning'} “${note.title}”',
            error,
          ),
        ),
      );
    }
  }

  /// The page showed the message.
  void clearMessage() {
    if (value.message != null) _emitState(value.copyWith());
  }

  void _emitState(NoteState state) {
    if (!isClosed) emit(state);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    unawaited(_watch.cancel());
    await super.close();
  }
}
