/// The Search lab's own kinds: rows that live on this device only.
///
/// They exist to show two things the synced kinds cannot. First, that
/// [Searchable] has nothing to do with sync — none of these tables has
/// `SyncColumns`, a server or an outbox, and they are indexed exactly the
/// same way. Second, what the index feels like at twenty thousand rows, which
/// is more than anybody will type into the todo list by hand.
///
/// Three shapes on purpose:
/// - [Articles] keep their text in child rows ([ArticleSections]) — the
///   `content` + `dependsOn` case, which is how a real note editor stores
///   paragraphs;
/// - [Quotes] are two short columns, the simplest possible kind;
/// - [Messages] add a [Messages.channel], declared as `SearchText.scope`, so
///   a search can be narrowed to one channel.
///
/// None of them has a `user_id` column, so their documents are shared by
/// every user of the database — like the todos and notes of this app, which
/// has no accounts.
///
/// Every table has `updated_at` because the search screen can sort by
/// recency: the engine stores that column next to the document and the app
/// never has to load the rows to order them.
library;

import 'package:drift/drift.dart';
import 'package:search_engine/search_engine.dart';

/// A lab article: a headline, a summary, and its text in [ArticleSections].
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_articles_updated_at '
  'ON articles (updated_at)',
)
class Articles extends Table with Searchable {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get summary => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  SearchText get searchText => SearchText(title: title, description: summary);
}

/// One section of an [Articles] row — where an article's searchable text
/// actually is.
///
/// The column is `body` and not `text` because `text()` is drift's own column
/// builder inside a table class.
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_article_sections_article '
  'ON article_sections (article_id)',
)
class ArticleSections extends Table {
  TextColumn get id => text()();

  /// The article this section belongs to. `SearchDependency(parentId:)` names
  /// this column, so writing a section queues its article for re-indexing.
  TextColumn get articleId => text()();

  TextColumn get heading => text()();
  TextColumn get body => text()();

  /// Position inside the article, so the assembled text keeps its order.
  IntColumn get ordinal => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A quotation: who said it, and what they said.
class Quotes extends Table with Searchable {
  TextColumn get id => text()();
  TextColumn get author => text()();
  TextColumn get body => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  /// The author is the headline of a hit and the quotation the line under it.
  @override
  SearchText get searchText => SearchText(title: author, description: body);
}

/// A chat message in a [channel].
@TableIndex.sql(
  'CREATE INDEX IF NOT EXISTS idx_messages_channel ON messages (channel)',
)
class Messages extends Table with Searchable {
  TextColumn get id => text()();
  TextColumn get sender => text()();
  TextColumn get body => text()();

  /// Where the message was written. Declared as `SearchText.scope`: the
  /// engine stores it next to the document instead of indexing it as text,
  /// so "only in #random" narrows a search without matching the word
  /// "random" in somebody's message.
  TextColumn get channel => text()();

  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  SearchText get searchText =>
      SearchText(title: sender, description: body, scope: channel);
}
