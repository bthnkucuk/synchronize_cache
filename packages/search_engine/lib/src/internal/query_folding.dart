import 'dart:math' as math;

import 'package:meta/meta.dart';
import 'package:search_engine/src/models/search_folding.dart';

/// One word of a query with every spelling worth looking for, the one the
/// user typed first.
@internal
typedef TermVariants = ({String term, List<String> variants});

/// Turns what a user typed into the spellings the index may hold.
///
/// The tokenizer folds accents but not letters that stand on their own
/// (`ı`, `ł`, `ø`, `ß`, `ά`, `ё`), so the query has to carry those
/// alternatives itself — never the stored text, which keeps its own glyphs
/// and its highlights.
///
/// Three sources, in this order:
/// 1. what the user typed, lower-cased the way the tokenizer does;
/// 2. its plain form, always: a query that contains a special letter of any
///    built-in [SearchFolding] also tries the letter it stands for. Such
///    characters are rare in queries, so this costs one variant;
/// 3. the other direction — plain letters turned back into special ones —
///    for the [SearchConfig.foldings] an app configured, plus whatever
///    `SearchConfig.queryVariants` adds.
///
/// Expansion happens per term and is capped, leftmost positions first: one
/// long word of plain letters cannot turn into thousands of variants.
@internal
final class QueryFolding {
  const QueryFolding({this.foldings = const {}, this.extra, this.cap = 16});

  /// What an app asked for, letting plain letters find the special ones.
  final Set<SearchFolding> foldings;

  /// `SearchConfig.queryVariants`: more spellings of a term from the app.
  final Iterable<String> Function(String term)? extra;

  /// Most spellings one term may turn into.
  final int cap;

  /// The terms of [query], each with its spellings. Empty when there is
  /// nothing to search for.
  List<TermVariants> terms(String query) => [
    for (final term in query.split(RegExp(r'\s+')))
      if (term.isNotEmpty) (term: term, variants: _variantsOf(term)),
  ];

  List<String> _variantsOf(String term) {
    final base = foldCase(term);
    final seeds = <String>{base, _toPlain(base)};
    for (final variant in extra?.call(term) ?? const <String>[]) {
      seeds.add(foldCase(variant));
    }

    final pairs = [for (final folding in foldings) ...folding.pairs];
    final variants = <String>{};
    for (final seed in seeds) {
      if (variants.length >= cap) break;
      variants.addAll(_expand(seed, pairs, cap - variants.length));
    }
    return variants.toList();
  }

  /// Every special letter this package knows, replaced by what it stands
  /// for — `ığdır` → `igdir`, `größe` → `grosse`.
  String _toPlain(String term) {
    var plain = term;
    for (final folding in SearchFolding.builtIn) {
      for (final (special, replacement) in folding.pairs) {
        plain = plain.replaceAll(special, replacement);
      }
    }
    return plain;
  }

  /// Branches [term] wherever a plain form of [pairs] occurs, from the left,
  /// until [limit] spellings exist.
  ///
  /// A plain letter can stand for more than one special one — `d` is `đ` in
  /// Croatian and `ð` in Icelandic — so a position branches into the plain
  /// form and every special form of it.
  List<String> _expand(String term, List<(String, String)> pairs, int limit) {
    if (pairs.isEmpty || limit <= 1) return [term];
    var spellings = <String>[''];
    var index = 0;
    while (index < term.length) {
      final matches = [
        for (final pair in pairs)
          if (term.startsWith(pair.$2, index)) pair,
      ];
      // Alternatives of different lengths at one position cannot be walked
      // side by side; the shorter ones are the ones that branch.
      final width = matches.isEmpty
          ? 1
          : matches.map((pair) => pair.$2.length).reduce(math.min);
      final branches = [
        for (final pair in matches)
          if (pair.$2.length == width) pair.$1,
      ];
      if (branches.isNotEmpty &&
          spellings.length * (branches.length + 1) <= limit) {
        final plain = term.substring(index, index + width);
        spellings = [
          for (final spelling in spellings) ...[
            spelling + plain,
            for (final special in branches) spelling + special,
          ],
        ];
      } else {
        final chunk = term.substring(index, index + width);
        spellings = [for (final spelling in spellings) spelling + chunk];
      }
      index += width;
    }
    return spellings;
  }

  /// Lower-cases the way the tokenizer does.
  ///
  /// `İ` is folded to a plain `i` rather than to Dart's `i` + combining dot,
  /// which the tokenizer would then have to strip again.
  static String foldCase(String text) =>
      text.replaceAll('İ', 'i').toLowerCase();
}
