import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/search/model/docs_search_query.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:super_sliver_list/super_sliver_list.dart';

/// The search palette's field and keyboard: what is typed, which answer
/// is the active one — Enter opens it — and the list scrolled to it.
///
/// Its state is the index of the active answer. The controllers the
/// palette's widgets need live here too, owned by the palette's provider
/// and disposed with it, so the palette stays a stateless widget.
///
/// Typing writes the URL — through `write`, the route's `setSearch` — a
/// short [debounce] after the last keystroke; the URL is what the search
/// follows. When the URL changes by itself — the browser's back and
/// forward — the field follows it (`queries`, the route's parameters).
final class SearchPaletteCubit extends CubitSignal<int> {
  new({
    required this._queries,
    required this._write,
    this.debounce = const Duration(milliseconds: 60),
  }) : super(
         initialState: 0,
         options: const SignalOptions(name: 'SearchPaletteCubit'),
       ) {
    final text = _search.text;
    // The palette opens with its search selected: typing replaces it,
    // and the arrows and Enter act on its answers.
    controller = TextEditingController.fromValue(
      TextEditingValue(
        text: text,
        selection: TextSelection(baseOffset: 0, extentOffset: text.length),
      ),
    );
    _queries.addListener(_followUrl);
  }

  /// How long typing has to pause before the URL — and so the search —
  /// follows it.
  final Duration debounce;

  final ValueListenable<Map<String, String>> _queries;
  final void Function(DocsSearchQuery next) _write;
  Timer? _pending;

  /// The field's text.
  late final TextEditingController controller;

  /// The field's focus: the palette takes it when it opens, and `/` gives
  /// it back from elsewhere in the palette.
  final focusNode = FocusNode(debugLabel: 'Search palette field');

  /// The list of answers, for keeping the active one in view.
  final scrollController = ScrollController();
  final listController = ListController();

  DocsSearchQuery get _search => DocsSearchQuery.fromQueries(_queries.value);

  /// What typing does: the first answer becomes the active one, and the
  /// URL follows once the typing pauses.
  void typed(String text) {
    emit(0);
    _pending?.cancel();
    _pending = Timer(debounce, () {
      if (!isClosed) _write(_search.copyWith(text: text));
    });
  }

  /// Searches for [text] at once — a recent search picked from the list.
  void searchFor(String text) {
    _pending?.cancel();
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    emit(0);
    _write(_search.copyWith(text: text));
    focusNode.requestFocus();
  }

  /// Orders the answers by [sort].
  void sortBy(SearchSort sort) {
    _pending?.cancel();
    emit(0);
    _write(DocsSearchQuery(text: controller.text, sort: sort));
  }

  /// Moves the active answer by [delta], within the [count] answers there
  /// are — from the one the list shows as active, which is the last one
  /// when the answers have become fewer than the index.
  void move(int delta, {required int count}) {
    if (count == 0) return;
    final from = value.clamp(0, count - 1);
    emit((from + delta).clamp(0, count - 1));
  }

  /// Makes answer [index] the active one — the pointer is over it.
  void activate(int index) => emit(index);

  /// Whatever was typed and not yet written is dropped: the palette is
  /// closing, or opening an answer.
  void settle() => _pending?.cancel();

  /// Scrolls the list so that its item [item] is in view — the row of the
  /// active answer, after the arrows moved it. Nothing moves when it is.
  void reveal(int item) {
    if (!listController.isAttached || !scrollController.hasClients) return;
    final range =
        listController.unobstructedVisibleRange ?? listController.visibleRange;
    if (range == null) return;
    final (first, last) = range;
    if (item > first && item < last) return;
    listController.jumpToItem(
      index: item,
      scrollController: scrollController,
      alignment: item <= first ? 0 : 1,
    );
  }

  /// The URL changed without the field: the browser's back or forward.
  void _followUrl() {
    if (isClosed) return;
    final text = _search.text;
    if (controller.text == text) return;
    _pending?.cancel();
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    emit(0);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _pending?.cancel();
    _queries.removeListener(_followUrl);
    controller.dispose();
    focusNode.dispose();
    scrollController.dispose();
    listController.dispose();
    await super.close();
  }
}
