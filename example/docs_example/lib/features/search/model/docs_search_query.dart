import 'package:docs_example/features/docs/cubit/docs_index.dart';
import 'package:equatable/equatable.dart';
import 'package:search_engine/search_engine.dart';

/// The docs search a URL describes — ire's query codec (aiNote's
/// `ProjectFilter`): read from the search route's query parameters with
/// [fromQueries], written back over them with [applyToQueries].
///
/// The route's parameters are the one source of the search: the palette's
/// field and its order chips write them through `SearchRoute.setSearch`,
/// the palette's cubit and widgets read them — nothing writes a search
/// anywhere else.
final class DocsSearchQuery extends Equatable {
  const new({this.text = '', this.sort = SearchSort.relevance});

  /// The search [queries] describe; keys it does not know are no concern of
  /// it.
  factory fromQueries(Map<String, String> queries) => DocsSearchQuery(
    text: queries[textKey] ?? '',
    sort:
        SearchSort.values.asNameMap()[queries[sortKey]] ?? SearchSort.relevance,
  );

  /// `?q=`: what was typed.
  static const textKey = 'q';

  /// `?sort=`: how the hits are ordered, when not by relevance.
  static const sortKey = 'sort';

  final String text;
  final SearchSort sort;

  /// Whether nothing is searched for.
  bool get isEmpty => text.trim().isEmpty;

  /// [base] with this search over it: its own keys set — the defaults left
  /// out, so a URL says only what is not obvious — and every other key (a
  /// sticky `?device=`) where it was.
  Map<String, String> applyToQueries(Map<String, String> base) {
    final next = {...base}
      ..remove(textKey)
      ..remove(sortKey);
    if (text.isNotEmpty) next[textKey] = text;
    if (sort != SearchSort.relevance) next[sortKey] = sort.name;
    return next;
  }

  DocsSearchQuery copyWith({String? text, SearchSort? sort}) =>
      DocsSearchQuery(text: text ?? this.text, sort: sort ?? this.sort);

  /// The search the engine runs.
  SearchQuery toSearchQuery() =>
      SearchQuery(text: text, kinds: const {DocsIndex.kind}, sort: sort);

  @override
  List<Object?> get props => [text, sort];
}
