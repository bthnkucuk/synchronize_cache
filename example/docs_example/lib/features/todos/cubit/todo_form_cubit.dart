import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/todos/data/todo_repository.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the todo form holds: every field it shows.
@immutable
final class TodoFormValues {
  const new({
    this.title = '',
    this.description = '',
    this.priority = 3,
    this.dueDate,
    this.completed = false,
  });

  /// The values of [todo], as the form opens on it.
  factory of(Todo todo) => TodoFormValues(
    title: todo.title,
    description: todo.description ?? '',
    priority: todo.priority,
    dueDate: todo.dueDate,
    completed: todo.completed,
  );

  final String title;
  final String description;

  /// 1 to 5, 1 the most urgent.
  final int priority;
  final DateTime? dueDate;
  final bool completed;

  TodoFormValues copyWith({
    String? title,
    String? description,
    int? priority,
    Value<DateTime?> dueDate = const Value.absent(),
    bool? completed,
  }) => TodoFormValues(
    title: title ?? this.title,
    description: description ?? this.description,
    priority: priority ?? this.priority,
    dueDate: dueDate.present ? dueDate.value : this.dueDate,
    completed: completed ?? this.completed,
  );

  @override
  bool operator ==(Object other) =>
      other is TodoFormValues &&
      other.title == title &&
      other.description == description &&
      other.priority == priority &&
      other.dueDate == dueDate &&
      other.completed == completed;

  @override
  int get hashCode =>
      Object.hash(title, description, priority, dueDate, completed);

  @override
  String toString() => 'TodoFormValues($title)';
}

/// The todo form's state: its values, whether the calendar is open, and
/// what the last save came to.
@immutable
final class TodoFormState {
  const new({
    required this.values,
    this.calendarOpen = false,
    this.saving = false,
    this.titleError,
    this.failure,
  });

  final TodoFormValues values;
  final bool calendarOpen;
  final bool saving;

  /// What is wrong with the title, when Save found something.
  final String? titleError;

  /// Why the last save did not go through: shown in the form, which stays
  /// open and usable.
  final String? failure;

  TodoFormState copyWith({
    TodoFormValues? values,
    bool? calendarOpen,
    bool? saving,
    String? titleError,
    String? failure,
  }) => TodoFormState(
    values: values ?? this.values,
    calendarOpen: calendarOpen ?? this.calendarOpen,
    saving: saving ?? this.saving,
    titleError: titleError,
    failure: failure,
  );

  @override
  bool operator ==(Object other) =>
      other is TodoFormState &&
      other.values == values &&
      other.calendarOpen == calendarOpen &&
      other.saving == saving &&
      other.titleError == titleError &&
      other.failure == failure;

  @override
  int get hashCode =>
      Object.hash(values, calendarOpen, saving, titleError, failure);
}

/// The todo form — a new todo, or the edit of [todo] — as a sheet over the
/// demo's window.
///
/// Its text fields' controllers live here, closed with it. While the edit
/// of a todo differs from the todo, the form keeps it as the draft of the
/// todo's tab ([DemoDrafts], by [tabId]): saved or cancelled, the draft
/// goes; the sheet closed any other way — a swipe, a tap outside, the
/// browser's back — the draft stays, the tab shows it is dirty, and the
/// form opens on it again.
///
/// Saving writes to the database and queues the change in the same
/// transaction; only the fields the form changed go into the change, laid
/// over the row as it is now (`TodoRepository.update`).
final class TodoFormCubit extends CubitSignal<TodoFormState> {
  new({
    required this._todos,
    this.todo,
    this._drafts,
    this.tabId,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       super(
         initialState: TodoFormState(
           values: _opening(todo, _drafts?.of(tabId ?? '')),
         ),
         options: const SignalOptions(name: 'TodoFormCubit'),
       ) {
    title.text = value.values.title;
    description.text = value.values.description;
    title.addListener(_typed);
    description.addListener(_typed);
  }

  /// The values the form opens with: the tab's draft, or [todo]'s, or a new
  /// todo's.
  static TodoFormValues _opening(Todo? todo, DemoDraft? draft) =>
      switch (draft?.values) {
        final TodoFormValues values => values,
        _ => todo == null ? const TodoFormValues() : TodoFormValues.of(todo),
      };

  final TodoRepository _todos;

  /// The todo being edited; `null` for a new one.
  final Todo? todo;

  final DemoDrafts? _drafts;

  /// The tab whose draft this form keeps; `null`: it keeps none.
  final String? tabId;
  final DateTime Function() _now;

  /// The title field's controller.
  final title = TextEditingController();

  /// The description field's controller.
  final description = TextEditingController();

  /// Whether it edits a todo, rather than making one.
  bool get editing => todo != null;

  void _typed() => _changeAndEmit(
    value.values.copyWith(title: title.text, description: description.text),
  );

  /// The priority: 1 to 5.
  void setPriority(int priority) =>
      _changeAndEmit(value.values.copyWith(priority: priority));

  /// The due date, or none; picking one closes the calendar.
  void setDueDate(DateTime? dueDate) => _changeAndEmit(
    value.values.copyWith(dueDate: Value(dueDate)),
    calendarOpen: false,
  );

  /// Done, or not.
  void setCompleted(bool completed) =>
      _changeAndEmit(value.values.copyWith(completed: completed));

  /// Opens or closes the calendar to pick the due date from.
  void toggleCalendar() {
    if (!isClosed) {
      emit(value.copyWith(calendarOpen: !value.calendarOpen));
    }
  }

  /// The first day the calendar offers, and the last.
  DateTime get firstDate => _now().subtract(const Duration(days: 365));
  DateTime get lastDate => _now().add(const Duration(days: 365 * 5));

  /// The day the calendar opens on.
  DateTime get calendarDate {
    final due = value.values.dueDate?.toLocal();
    final today = _now();
    if (due == null || due.isBefore(firstDate) || due.isAfter(lastDate)) {
      return today;
    }
    return due;
  }

  void _changeAndEmit(TodoFormValues values, {bool? calendarOpen}) {
    if (isClosed) return;
    emit(
      TodoFormState(
        values: values,
        calendarOpen: calendarOpen ?? value.calendarOpen,
      ),
    );
    _keepDraft(values);
  }

  /// Keeps the edit as the tab's draft while it differs from the todo.
  void _keepDraft(TodoFormValues values) {
    final drafts = _drafts;
    final id = tabId;
    final todo = this.todo;
    if (drafts == null || id == null || todo == null) return;
    if (values == TodoFormValues.of(todo)) {
      drafts.discard(id);
    } else {
      final label = values.title.trim();
      drafts.put(
        id,
        DemoDraft(label: label.isEmpty ? todo.title : label, values: values),
      );
    }
  }

  /// What is wrong with [text] as a title, or `null`.
  static String? checkTitle(String text) {
    final title = text.trim();
    if (title.isEmpty) return 'A todo needs a title';
    // The counter counts what you see; the database counts UTF-16 code
    // units, and an emoji is two or more of them.
    if (title.length > Todo.maxTitleLength) {
      return 'Too long to store: ${Todo.maxTitleLength} characters at most, '
          'and an emoji counts as two or more';
    }
    return null;
  }

  /// Saves the form: a new todo, or the fields of [todo] that changed.
  /// Returns whether it was saved; when it was not, the form says why and
  /// stays usable.
  Future<bool> save() async {
    if (value.saving) return false;
    final problem = checkTitle(value.values.title);
    if (problem != null) {
      emit(value.copyWith(titleError: problem));
      return false;
    }
    emit(value.copyWith(saving: true));
    final values = value.values;
    final description = values.description.trim();
    try {
      final todo = this.todo;
      if (todo == null) {
        await _todos.create(
          title: values.title.trim(),
          description: description.isEmpty ? null : description,
          priority: values.priority,
          dueDate: values.dueDate,
        );
      } else {
        await _todos.update(
          todo,
          title: values.title.trim(),
          description: Value(description.isEmpty ? null : description),
          priority: values.priority,
          dueDate: Value(values.dueDate),
          completed: values.completed,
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
    description.removeListener(_typed);
    title.dispose();
    description.dispose();
    await super.close();
  }
}
