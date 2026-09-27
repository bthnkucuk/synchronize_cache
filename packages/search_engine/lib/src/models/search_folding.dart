import 'package:meta/meta.dart';

/// Letters that mean the same thing to a reader but not to the tokenizer.
///
/// `trigram remove_diacritics 1` folds accents: `é`→`e`, `ş`→`s`, `ğ`→`g`,
/// `İ`→`i`. It does not fold letters that are their own letter (`ı`, `ł`,
/// `ø`, `đ`, `ð`, `þ`), ligatures (`ß`, `æ`, `œ`) or the accented letters of
/// non-Latin scripts (`ά`, `ё`, `й`) — nothing in Unicode says they are
/// variants of anything.
///
/// A folding closes that gap on the query side, so the text and the
/// highlights an app stores stay exactly as they were written:
///
/// ```dart
/// SearchConfig(foldings: {SearchFolding.turkish, SearchFolding.german})
/// ```
///
/// Only the configured foldings let a query with the plain letter find the
/// special one (`igdir` → `Iğdır`, `strasse` → `Straße`) — plain letters are
/// everywhere, so those variants are built only when an app asks for them.
/// The other direction is always on for every folding here: a query that
/// already contains `ß`, `ı` or `ά` also tries the plain form, which costs
/// one variant.
@immutable
final class const SearchFolding(
  /// What this folding is called, for error messages and debugging.
  final String name,

  /// Pairs of `(special, plain)`. The two sides may have different lengths
  /// (`ß` ↔ `ss`); only queries are rewritten, so that is free.
  final List<(String special, String plain)> pairs,
) {
  /// Turkish dotless `ı`. `I` folds to `i` in Unicode, so `IĞDIR` is indexed
  /// as `igdir` and only this folding makes `ığdır` find it.
  static const SearchFolding turkish = SearchFolding('turkish', [('ı', 'i')]);

  /// German `ß`, which is written `ss` as often as not.
  static const SearchFolding german = SearchFolding('german', [('ß', 'ss')]);

  /// Danish, Norwegian and Faroese `ø` and `æ`.
  static const SearchFolding nordic = SearchFolding('nordic', [
    ('ø', 'o'),
    ('æ', 'ae'),
  ]);

  /// Polish crossed `ł`.
  static const SearchFolding polish = SearchFolding('polish', [('ł', 'l')]);

  /// Croatian and Serbian `đ`.
  static const SearchFolding southSlavic = SearchFolding('southSlavic', [
    ('đ', 'd'),
  ]);

  /// Icelandic thorn and eth.
  static const SearchFolding icelandic = SearchFolding('icelandic', [
    ('þ', 'th'),
    ('ð', 'd'),
  ]);

  /// French `œ`.
  static const SearchFolding french = SearchFolding('french', [('œ', 'oe')]);

  /// Greek tonos and dialytika, which the tokenizer leaves alone.
  static const SearchFolding greek = SearchFolding('greek', [
    ('ά', 'α'),
    ('έ', 'ε'),
    ('ή', 'η'),
    ('ί', 'ι'),
    ('ό', 'ο'),
    ('ύ', 'υ'),
    ('ώ', 'ω'),
    ('ϊ', 'ι'),
    ('ϋ', 'υ'),
    ('ΐ', 'ι'),
    ('ΰ', 'υ'),
  ]);

  /// Russian `ё` and `й`, which readers type as `е` and `и`.
  static const SearchFolding cyrillic = SearchFolding('cyrillic', [
    ('ё', 'е'),
    ('й', 'и'),
  ]);

  /// Every folding this package knows. A query that contains one of their
  /// special letters always tries the plain form as well, whatever an app
  /// configured.
  static const List<SearchFolding> builtIn = [
    turkish,
    german,
    nordic,
    polish,
    southSlavic,
    icelandic,
    french,
    greek,
    cyrillic,
  ];

  @override
  String toString() => 'SearchFolding($name)';
}
