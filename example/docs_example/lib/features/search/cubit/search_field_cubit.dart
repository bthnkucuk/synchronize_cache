import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/search/model/app_search_query.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The search field of the demo's search tab: its text follows the URL's
/// `q` — a link, the browser's back — and what is typed goes to the URL,
/// once the `#tags` in it that name a channel have become picked chips.
///
/// A tag becomes a chip once it is finished — a space follows it, or the
/// field was submitted — so `#gen` on the way to `#genel` is left alone,
/// and so is `#genel` until the space after it: a channel that begins
/// another word does not swallow it. A `#word` that names no channel is
/// text, searched for as it is; and while only kinds without channels are
/// picked, there are no chips to turn a tag into. The field's controller
/// lives here, closed with the tab's view; the state is the URL's text.
final class SearchFieldCubit extends CubitSignal<String> {
  new({required this._queries, required this._write, required this._channels})
    : super(
        initialState: AppSearchQuery.fromQueries(_queries.value).text,
        options: const SignalOptions(name: 'SearchFieldCubit'),
      ) {
    controller
      ..text = value
      ..addListener(_typed);
    _queries.addListener(_followUrl);
  }

  /// The search tab's query parameters.
  final ValueListenable<Map<String, String>> _queries;

  /// Writes a search to the URL — the tab's `setSearch`.
  final void Function(AppSearchQuery next) _write;

  /// The channels the index knows, as the search's cubit last read them.
  final List<String> Function() _channels;

  /// The field's controller.
  final controller = TextEditingController();

  /// The search the URL describes.
  AppSearchQuery get _search => AppSearchQuery.fromQueries(_queries.value);

  /// The URL changed: the field shows its text, unless it already does.
  void _followUrl() {
    if (isClosed) return;
    final text = _search.text;
    emit(text);
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _typed() {
    if (isClosed || controller.text == _search.text) return;
    if (takeTags()) return;
    _write(_search.copyWith(text: controller.text));
  }

  /// The field was submitted: a tag at its end is finished too.
  void submitted() => takeTags(finished: true);

  /// Empties the field: the search's other parts stay.
  void clear() => _write(_search.copyWith(text: ''));

  /// Turns the finished tags in the field that name a channel into picked
  /// chips, takes them out of the text, and writes both to the URL — which
  /// brings the rest back to the field. Whether there were any.
  ///
  /// Also what a new list of channels calls: a tag typed before its
  /// channel was known is taken now.
  bool takeTags({bool finished = false}) {
    if (isClosed) return false;
    final search = _search;
    if (!search.reachesScopes) return false;
    final text = controller.text;
    final typing = finished ? '' : _lastWord.stringMatch(text) ?? '';
    final tags = parseScopeTags(
      text.substring(0, text.length - typing.length),
      _channels(),
    );
    if (tags.scopes.isEmpty) return false;
    _write(
      search.copyWith(
        text: '${tags.text}$typing',
        scopes: {...search.scopes, ...tags.scopes},
      ),
    );
    return true;
  }

  /// The word at the end of the field, which the reader may still be
  /// typing.
  static final _lastWord = RegExp(r'\S*$');

  @override
  Future<void> close() async {
    if (isClosed) return;
    _queries.removeListener(_followUrl);
    controller
      ..removeListener(_typed)
      ..dispose();
    await super.close();
  }
}
