import 'package:bloc_signals/bloc_signals.dart';
import 'package:flutter/foundation.dart' show immutable, mapEquals;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What a form holds that is not saved yet: the tab it belongs to by that
/// tab's id, the title it shows, and the form's values.
@immutable
final class DemoDraft {
  const new({required this.label, required this.values});

  /// What the tab is about — the edited title — for the dialog that asks
  /// before the tab closes.
  final String label;

  /// The form's fields, as its cubit reads them back.
  final Object values;

  @override
  bool operator ==(Object other) =>
      other is DemoDraft && other.label == label && other.values == values;

  @override
  int get hashCode => Object.hash(label, values);

  @override
  String toString() => 'DemoDraft($label)';
}

/// The unsaved edits of the demo's tabs, by tab id — what makes a tab
/// "dirty".
///
/// A form sheet over a tab — the edit of a todo — puts its values here as
/// they are typed. Saved or cancelled, they go; closed any other way (a
/// swipe, a tap outside, the browser's back), they stay, the tab shows the
/// orange mark, and the form finds them again when it is opened again.
/// Closing a tab that has one asks first. A switch of user drops them all:
/// another user's edits are not this one's.
final class DemoDrafts extends CubitSignal<Map<String, DemoDraft>> {
  new()
    : super(
        initialState: const {},
        options: const SignalOptions(name: 'DemoDrafts'),
      );

  @override
  bool equals(
    Map<String, DemoDraft> previous,
    Map<String, DemoDraft> current,
  ) => mapEquals(previous, current);

  /// The draft of the tab [tabId], if it has one.
  DemoDraft? of(String tabId) => value[tabId];

  /// Whether the tab [tabId] holds unsaved edits.
  bool isDirty(String tabId) => value.containsKey(tabId);

  /// Keeps [draft] for the tab [tabId].
  void put(String tabId, DemoDraft draft) =>
      emit(Map.unmodifiable({...value, tabId: draft}));

  /// Drops the tab's draft: saved, cancelled, or thrown away.
  void discard(String tabId) {
    if (!value.containsKey(tabId)) return;
    emit(Map.unmodifiable({...value}..remove(tabId)));
  }

  /// Drops every draft — a switch of user.
  void clear() => emit(const {});
}
