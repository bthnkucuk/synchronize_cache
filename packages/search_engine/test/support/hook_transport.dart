import 'package:search_engine/search_engine.dart';
import 'package:search_engine/src/models/search_document.dart';
import 'package:search_engine/src/models/search_write.dart';

/// Wraps a transport and lets a test get between the engine and the index:
/// throw where a write would fail, or change the database underneath a pass
/// that is already running.
///
/// The hooks run inside the engine's own batch transaction, which is what
/// makes them useful — that is where the interesting races are.
final class HookTransport implements SearchTransport {
  HookTransport(
    this._inner, {
    this.onUpsertText,
    this.afterUpsertText,
    this.onUpsertContent,
    this.onWriteAll,
    this.onSearch,
    this.afterBeginRebuild,
  });

  final SearchTransport _inner;

  /// Called with the writes of a batch before they are written together.
  /// Throwing from it is how a test makes the batch fail, which makes the
  /// engine write the documents one at a time.
  final Future<void> Function(List<SearchWrite> writes)? onWriteAll;

  /// Called with the document that is about to be written. Throwing from it
  /// is how a test makes one write fail.
  final Future<void> Function(SearchDocument document)? onUpsertText;

  /// Called once the document has been written — where a test can look at
  /// what the index answers between two writes of the same pass.
  final Future<void> Function(SearchDocument document)? afterUpsertText;

  /// Called with the id whose content is about to be written.
  final Future<void> Function(String originalId)? onUpsertContent;

  /// Called before a search runs, and before a watched one is subscribed to
  /// — to make one query slower to answer than the next.
  final Future<void> Function(SearchQuery query)? onSearch;

  /// Called once a shadow rebuild table has been created by [beginRebuild].
  final Future<void> Function(String kind, String userId)? afterBeginRebuild;

  @override
  Future<Set<String>> prepare(Set<String> kinds, {required String userId}) =>
      _inner.prepare(kinds, userId: userId);

  @override
  Future<void> writeBatch(Future<void> Function() writes) =>
      _inner.writeBatch(writes);

  /// The batch as the inner transport writes it — unless a hook is on one
  /// of the writes, in which case they go one at a time through the hooks,
  /// which is what lets a hook fail one write of a pass.
  @override
  Future<void> writeAll(List<SearchWrite> writes) async {
    if (writes.length > 1) {
      await onWriteAll?.call(writes);
    }
    if (onUpsertText == null &&
        afterUpsertText == null &&
        onUpsertContent == null) {
      return _inner.writeAll(writes);
    }
    for (final write in writes) {
      switch (write) {
        case SearchUpsert(:final document, :final keepContent) when keepContent:
          await onUpsertText?.call(document);
          await _inner.writeAll([write]);
          await afterUpsertText?.call(document);
        case SearchUpsert():
          await _inner.writeAll([write]);
        case SearchContentWrite():
          await onUpsertContent?.call(write.originalId);
          await _inner.writeAll([write]);
        case SearchDelete():
          await _inner.writeAll([write]);
      }
    }
  }

  @override
  Future<void> deleteKind({required String userId, required String kind}) =>
      _inner.deleteKind(userId: userId, kind: kind);

  @override
  Future<void> deleteUser({required String userId}) =>
      _inner.deleteUser(userId: userId);

  @override
  Future<void> beginRebuild(String kind, {required String userId}) async {
    await _inner.beginRebuild(kind, userId: userId);
    await afterBeginRebuild?.call(kind, userId);
  }

  @override
  Future<void> finishRebuild(String kind, {required String userId}) =>
      _inner.finishRebuild(kind, userId: userId);

  @override
  bool isRebuilding(String kind, {required String userId}) =>
      _inner.isRebuilding(kind, userId: userId);

  @override
  Future<void> merge(Iterable<String> kinds, {required String userId}) =>
      _inner.merge(kinds, userId: userId);

  @override
  Stream<void> changes(List<String> kinds) => _inner.changes(kinds);

  @override
  Future<void> optimize(Iterable<String> kinds) => _inner.optimize(kinds);

  @override
  Future<Set<String>> verify(
    Iterable<String> kinds, {
    required String userId,
  }) => _inner.verify(kinds, userId: userId);

  @override
  Future<SearchResults> search(
    SearchQuery query, {
    required String userId,
    required List<String> kinds,
  }) async {
    await onSearch?.call(query);
    return _inner.search(query, userId: userId, kinds: kinds);
  }
}
