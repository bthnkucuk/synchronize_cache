import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:todo_advanced_frontend/models/note.dart';

void main() {
  group('Note', () {
    final now = DateTime.utc(2026, 1, 15, 10, 30);

    test('a new note has no attachment', () {
      final note = Note(id: 'n1', title: 'Groceries', updatedAt: now);

      expect(note.attachmentUrl, isNull);
      expect(note.toJson()['attachment_url'], isNull);
    });

    test('the attachment url travels as attachment_url', () {
      final note = Note(
        id: 'n1',
        title: 'Groceries',
        attachmentUrl: 'http://localhost:8080/attachments/n1',
        updatedAt: now,
      );

      expect(
        note.toJson()['attachment_url'],
        'http://localhost:8080/attachments/n1',
      );
      expect(Note.fromJson(note.toJson()), note);
    });

    test('a note the server sent without one reads as null', () {
      final note = Note.fromJson({
        'id': 'n1',
        'title': 'Groceries',
        'body': null,
        'pinned': false,
        'updated_at': now.toIso8601String(),
      });

      expect(note.attachmentUrl, isNull);
    });

    test('copyWith keeps the attachment when it is not mentioned', () {
      final note = Note(
        id: 'n1',
        title: 'Groceries',
        attachmentUrl: 'http://localhost:8080/attachments/n1',
        updatedAt: now,
      );

      expect(
        note.copyWith(title: 'Shopping').attachmentUrl,
        'http://localhost:8080/attachments/n1',
      );
    });

    test('two notes that differ only in their attachment are not equal', () {
      final without = Note(id: 'n1', title: 'Groceries', updatedAt: now);
      final with_ = without.copyWith(attachmentUrl: const Value('http://a/b'));

      expect(with_, isNot(without));
      expect(with_.hashCode, isNot(without.hashCode));
    });
  });
}
