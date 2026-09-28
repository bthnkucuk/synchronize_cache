import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The log's search field: its text follows the URL — the browser's back
/// and forward included — typing writes it, Esc clears it, and its focus
/// is what `/` gives the page.
///
/// Its state is the text in the field. The controller and the focus live
/// here, owned by the page's provider and disposed with it; the focus is
/// handed to the route while the field is built (`attach`), which is how
/// the app's `/` reaches it.
final class LogsFieldCubit extends CubitSignal<String> {
  new({
    required ValueListenable<Map<String, String>> queries,
    required this._write,
    this._attach,
    this._detach,
  }) : _queries = queries,
       super(
         initialState: LogsQuery.fromQueries(queries.value).text,
         options: const SignalOptions(name: 'LogsFieldCubit'),
       ) {
    controller = TextEditingController(text: value);
    queries.addListener(_followUrl);
    _attach?.call(focusNode);
  }

  final ValueListenable<Map<String, String>> _queries;
  final void Function(LogsQuery next) _write;
  final void Function(FocusNode focus)? _attach;
  final void Function(FocusNode focus)? _detach;

  /// The field's text.
  late final TextEditingController controller;

  /// The field's focus.
  final focusNode = FocusNode(debugLabel: 'Log search');

  LogsQuery get _query => LogsQuery.fromQueries(_queries.value);

  /// What typing does: the URL follows at once, in place, back to the
  /// first page; the list waits for the typing to pause.
  void typed(String text) {
    emit(text);
    _write(_query.copyWith(text: text, page: 1));
  }

  /// Esc: an empty field lets the focus go, anything else is cleared.
  void escape() {
    if (controller.text.isEmpty) {
      focusNode.unfocus();
      return;
    }
    controller.clear();
    typed('');
  }

  void _followUrl() {
    if (isClosed) return;
    final text = _query.text;
    emit(text);
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _queries.removeListener(_followUrl);
    _detach?.call(focusNode);
    controller.dispose();
    focusNode.dispose();
    await super.close();
  }
}
