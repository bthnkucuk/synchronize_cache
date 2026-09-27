import 'package:drift/drift.dart';
import 'package:search_engine/search_engine.dart';

/// One page of the documentation, as `assets/docs/manifest.json` describes
/// it: the rows the docs search indexes.
///
/// The body is not a column. The search engine asks for it through the
/// `content` callback of the registration (see `DocsIndex`), so the text is
/// read from wherever the pages come from — the bundled assets or a CDN —
/// and a page whose [hash] changed is simply written again: the triggers
/// queue it, and the engine reads the new body.
@DataClassName('DocRow')
class Docs extends Table with Searchable {
  /// The file name without `.md`, which is also the page's URL:
  /// `/docs/<slug>`.
  TextColumn get slug => text()();

  /// The page's first `#` heading.
  TextColumn get title => text()();

  /// The page's first paragraph, what a hit shows when the match is not in
  /// the body.
  TextColumn get description => text()();

  /// Where the page sits in the sidebar.
  IntColumn get position => integer()();

  /// The manifest's hash of the page's source: a different one means the
  /// page changed and has to be indexed again.
  TextColumn get hash => text()();

  /// When this device stored this version of the page.
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {slug};

  @override
  String get searchKind => 'docs';

  @override
  String get searchIdColumn => 'slug';

  /// The pages belong to everybody: they are indexed once per device, under
  /// the shared scope, and found before anybody signs in.
  @override
  String? get searchUserColumn => null;

  @override
  SearchText get searchText =>
      SearchText(title: title, description: description);
}
