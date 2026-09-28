import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/notes/data/note_repository.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the note form holds.
@immutable
final class NoteFormValues {
  const new({this.title = '', this.body = '', this.pinned = false});

  /// The values of [note], as the form opens on it.
  factory of(Note note) => NoteFormValues(
    title: note.title,
    body: note.body ?? '',
    pinned: note.pinned,
  );

  final String title;
  final String body;
  final bool pinned;

  NoteFormValues copyWith({String? title, String? body, bool? pinned}) =>
      NoteFormValues(
        title: title ?? this.title,
        body: body ?? this.body,
        pinned: pinned ?? this.pinned,
      );

  @override
  bool operator ==(Object other) =>
      other is NoteFormValues &&
      other.title == title &&
      other.body == body &&
      other.pinned == pinned;

  @override
  int get hashCode => Object.hash(title, body, pinned);

  @override
  String toString() => 'NoteFormValues($title)';
}

/// The note form's state: its values, and what the last save came to.
@immutable
final class NoteFormState {
  const new({
    required this.values,
    this.saving = false,
    this.titleError,
    this.failure,
  });

  final NoteFormValues values;
  final bool saving;
  final String? titleError;

  /// Why the last save did not go through, shown in the form.
  final String? failure;

  NoteFormState copyWith({
    NoteFormValues? values,
    bool? saving,
    String? titleError,
    String? failure,
  }) => NoteFormState(
    values: values ?? this.values,
    saving: saving ?? this.saving,
    titleError: titleError,
    failure: failure,
  );

  @override
  bool operator ==(Object other) =>
      other is NoteFormState &&
      other.values == values &&
      other.saving == saving &&
      other.titleError == titleError &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(values, saving, titleError, failure);
}

/// The note form — a new note, or the edit of [note] — as a sheet over the
/// window. Like the todo form: its controllers live here, an unsaved edit
/// is the note tab's draft ([DemoDrafts]) until it is saved or cancelled,
/// and only the fields that changed go into the change.
final class NoteFormCubit extends CubitSignal<NoteFormState> {
  new({required this._notes, this.note, this._drafts, this.tabId})
    : super(
        initialState: NoteFormState(
          values: switch (_drafts?.of(tabId ?? '')?.values) {
            final NoteFormValues values => values,
            _ =>
              note == null ? const NoteFormValues() : NoteFormValues.of(note),
          },
        ),
        options: const SignalOptions(name: 'NoteFormCubit'),
      ) {
    title.text = value.values.title;
    body.text = value.values.body;
    title.addListener(_typed);
    body.addListener(_typed);
  }

  final NoteRepository _notes;

  /// The note being edited; `null` for a new one.
  final Note? note;
  final DemoDrafts? _drafts;

  /// The tab whose draft this form keeps; `null`: it keeps none.
  final String? tabId;

  final title = TextEditingController();
  final body = TextEditingController();

  bool get editing => note != null;

  void _typed() =>
      _changeAndEmit(value.values.copyWith(title: title.text, body: body.text));

  /// Pinned notes stay at the top of the list.
  void setPinned(bool pinned) =>
      _changeAndEmit(value.values.copyWith(pinned: pinned));

  void _changeAndEmit(NoteFormValues values) {
    if (isClosed) return;
    emit(NoteFormState(values: values));
    final drafts = _drafts;
    final id = tabId;
    final note = this.note;
    if (drafts == null || id == null || note == null) return;
    if (values == NoteFormValues.of(note)) {
      drafts.discard(id);
    } else {
      final label = values.title.trim();
      drafts.put(
        id,
        DemoDraft(label: label.isEmpty ? note.title : label, values: values),
      );
    }
  }

  /// What is wrong with [text] as a title, or `null`.
  static String? checkTitle(String text) {
    final title = text.trim();
    if (title.isEmpty) return 'A note needs a title';
    if (title.length > Note.maxTitleLength) {
      return 'Too long to store: ${Note.maxTitleLength} characters at most, '
          'and an emoji counts as two or more';
    }
    return null;
  }

  /// Saves the form. Returns whether it was saved; when it was not, the
  /// form says why and stays usable.
  Future<bool> save() async {
    if (value.saving) return false;
    final problem = checkTitle(value.values.title);
    if (problem != null) {
      emit(value.copyWith(titleError: problem));
      return false;
    }
    emit(value.copyWith(saving: true));
    final values = value.values;
    final body = values.body.trim();
    try {
      final note = this.note;
      if (note == null) {
        await _notes.create(
          title: values.title.trim(),
          body: body.isEmpty ? null : body,
          pinned: values.pinned,
        );
      } else {
        await _notes.update(
          note,
          title: values.title.trim(),
          body: Value(body.isEmpty ? null : body),
          pinned: values.pinned,
        );
      }
    } on Object catch (error) {
      if (!isClosed) {
        emit(value.copyWith(saving: false, failure: 'Not saved: $error'));
      }
      return false;
    }
    _forgetDraft();
    if (!isClosed) emit(value.copyWith(saving: false));
    return true;
  }

  /// The form is given up on: its draft goes.
  void cancel() => _forgetDraft();

  void _forgetDraft() {
    final id = tabId;
    if (id != null) _drafts?.discard(id);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    title.removeListener(_typed);
    body.removeListener(_typed);
    title.dispose();
    body.dispose();
    await super.close();
  }
}
