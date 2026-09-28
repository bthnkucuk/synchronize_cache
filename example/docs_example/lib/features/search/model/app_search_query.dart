import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:search_engine/search_engine.dart';

/// The demo's search a URL describes — `/app/search?q=&kinds=&scopes=&
/// sort=&page=` — read from the search tab's query parameters with
/// [fromQueries], written back over them with [applyToQueries] (ire's query
/// codec, like the docs' `DocsSearchQuery`).
///
/// The URL is the one source of the search: the field, the chips, the sort
/// and "Show more" write it through `SearchTab.setSearch`; the search's
/// cubit reads it and nothing else.
final class AppSearchQuery extends Equatable {
  const new({
    this.text = '',
    this.kinds,
    this.scopes = const {},
    this.sort = SearchSort.relevance,
    this.page = 1,
  });

  /// The search [queries] describe; a key it does not know — the sticky
  /// `?device=` — is no concern of it, and a value it cannot read is the
  /// default.
  factory fromQueries(Map<String, String> queries) {
    Set<String>? list(String? value) {
      final items = {
        for (final item in (value ?? '').split(','))
          if (item.trim().isNotEmpty) item.trim(),
      };
      return items.isEmpty ? null : items;
    }

    final kinds = list(queries[kindsKey])?.intersection(allKinds);
    return AppSearchQuery(
      text: queries[textKey] ?? '',
      kinds: kinds == null || kinds.isEmpty ? null : kinds,
      scopes: list(queries[scopesKey]) ?? const {},
      sort:
          SearchSort.values.asNameMap()[queries[sortKey]] ??
          SearchSort.relevance,
      page: switch (int.tryParse(queries[pageKey] ?? '')) {
        final page? when page > 1 => page,
        _ => 1,
      },
    );
  }

  static const textKey = 'q';
  static const kindsKey = 'kinds';
  static const scopesKey = 'scopes';
  static const sortKey = 'sort';
  static const pageKey = 'page';

  /// Every kind the demo indexes, in the order the chips show them.
  static const allKinds = {'todos', 'notes', 'articles', 'quotes', 'messages'};

  /// The one kind whose documents are in scopes: the messages' channels.
  static const scopedKind = 'messages';

  /// What was typed, `#tags` taken out.
  final String text;

  /// The kinds searched; `null` for every kind.
  final Set<String>? kinds;

  /// The channels picked; empty narrows nothing.
  final Set<String> scopes;
  final SearchSort sort;

  /// How many pages are on screen: the first, and one per "Show more".
  final int page;

  /// Whether the messages — the one kind with channels — can answer.
  bool get reachesScopes => kinds?.contains(scopedKind) ?? true;

  /// [base] with this search over it: its own keys set — the defaults left
  /// out, so a URL says only what is not obvious — and every other key
  /// where it was.
  Map<String, String> applyToQueries(Map<String, String> base) {
    final next = {...base}
      ..remove(textKey)
      ..remove(kindsKey)
      ..remove(scopesKey)
      ..remove(sortKey)
      ..remove(pageKey);
    if (text.isNotEmpty) next[textKey] = text;
    final kinds = this.kinds;
    if (kinds != null) {
      next[kindsKey] = [
        for (final kind in allKinds)
          if (kinds.contains(kind)) kind,
      ].join(',');
    }
    if (scopes.isNotEmpty) next[scopesKey] = ([...scopes]..sort()).join(',');
    if (sort != SearchSort.relevance) next[sortKey] = sort.name;
    if (page > 1) next[pageKey] = '$page';
    return next;
  }

  /// A copy with the given parts changed. A new question starts from the
  /// first page again, unless [page] says otherwise; and a kind without
  /// channels drops the picked ones — a channel nobody can see must not
  /// keep filtering.
  AppSearchQuery copyWith({
    String? text,
    Set<String>? kinds,
    bool everyKind = false,
    Set<String>? scopes,
    SearchSort? sort,
    int? page,
  }) {
    final nextKinds = everyKind ? null : kinds ?? this.kinds;
    final reaches = nextKinds?.contains(scopedKind) ?? true;
    final asked = AppSearchQuery(
      text: text ?? this.text,
      kinds: nextKinds,
      scopes: reaches ? scopes ?? this.scopes : const {},
      sort: sort ?? this.sort,
    );
    return AppSearchQuery(
      text: asked.text,
      kinds: asked.kinds,
      scopes: asked.scopes,
      sort: asked.sort,
      page: page ?? (asked.sameSearch(this) ? this.page : 1),
    );
  }

  /// [kind] added to the kinds searched, or taken out of them — what a tap
  /// on its chip does. Every kind picked, or none, is no filter at all.
  AppSearchQuery toggleKind(String kind) {
    final picked = {...?kinds};
    if (!picked.remove(kind)) picked.add(kind);
    return picked.isEmpty || picked.containsAll(allKinds)
        ? copyWith(everyKind: true)
        : copyWith(kinds: picked);
  }

  /// [scope] picked, or unpicked — what a tap on a channel's chip does.
  AppSearchQuery toggleScope(String scope) => copyWith(
    scopes: scopes.contains(scope)
        ? scopes.difference({scope})
        : {...scopes, scope},
  );

  /// Whether [other] asks the same question — whatever page it is on.
  bool sameSearch(AppSearchQuery other) =>
      other.text == text &&
      _sameKinds(other.kinds, kinds) &&
      setEquals(other.scopes, scopes) &&
      other.sort == sort;

  static bool _sameKinds(Set<String>? a, Set<String>? b) =>
      a == null || b == null ? a == b : setEquals(a, b);

  @override
  List<Object?> get props => [
    text,
    kinds == null ? null : ([...kinds!]..sort()),
    [...scopes]..sort(),
    sort,
    page,
  ];
}
