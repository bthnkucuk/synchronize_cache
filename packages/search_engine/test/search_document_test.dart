import 'package:search_engine/src/models/search_document.dart';
import 'package:test/test.dart';

/// Builds a fresh, non-const instance: identical `const` instances are
/// canonicalized, which would let `==` pass on identity alone.
SearchDocument document({
  String originalId = 'o',
  String userId = 'u',
  String kind = 'k',
  String title = 't',
  String description = 'd',
  String content = 'c',
  String? scope = 'project-1',
  DateTime? updatedAt,
}) => SearchDocument(
  originalId: originalId,
  userId: userId,
  kind: kind,
  title: title,
  description: description,
  content: content,
  scope: scope,
  updatedAt: updatedAt ?? DateTime.utc(2026, 9, 21),
);

void main() {
  test('value equality covers every field', () {
    expect(document(), equals(document()));
    expect(document().hashCode, equals(document().hashCode));
    for (final other in [
      document(originalId: 'other'),
      document(userId: 'other'),
      document(kind: 'other'),
      document(title: 'other'),
      document(description: 'other'),
      document(content: 'other'),
      document(scope: 'other'),
      document(updatedAt: DateTime.utc(2020)),
    ]) {
      expect(document(), isNot(equals(other)));
    }
  });

  test('toString says what it is', () {
    expect(document().toString(), contains('k/o'));
  });
}
