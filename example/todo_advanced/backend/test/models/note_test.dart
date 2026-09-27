import 'package:test/test.dart';
import 'package:todo_advanced_backend/models/note.dart';

void main() {
  group('Note JSON', () {
    test('survives a round trip with an attachment', () {
      final note = Note(
        id: 'note-1',
        userId: 'alice',
        title: 'Interview',
        body: 'Ada, 40 minutes',
        pinned: true,
        attachmentUrl: 'http://localhost:8080/attachments/note-1',
        updatedAt: DateTime.utc(2026, 9, 21, 12, 30, 15, 250),
      );

      final json = note.toJson();
      expect(
        json['attachment_url'],
        'http://localhost:8080/attachments/note-1',
      );

      final decoded = Note.fromJson(json);
      expect(decoded.attachmentUrl, note.attachmentUrl);
      expect(decoded.toJson(), json);
    });

    test('a note without an attachment has a null attachment_url', () {
      final note = Note(
        id: 'note-1',
        userId: 'alice',
        title: 'Plain',
        updatedAt: DateTime.utc(2026, 9, 21),
      );

      expect(note.toJson()['attachment_url'], isNull);
      expect(Note.fromJson(note.toJson()).attachmentUrl, isNull);
    });

    // What `POST /simulate/attach` does to a note it finds.
    test('copyWith sets the address and leaves the rest alone', () {
      final note = Note(
        id: 'note-1',
        userId: 'alice',
        title: 'Interview',
        body: 'Ada, 40 minutes',
        pinned: true,
        updatedAt: DateTime.utc(2026, 9, 21),
      );

      final attached = note.copyWith(
        attachmentUrl: 'http://localhost/attachments/note-1',
        updatedAt: DateTime.utc(2026, 9, 21, 1),
      );

      expect(attached.attachmentUrl, 'http://localhost/attachments/note-1');
      expect(attached.title, 'Interview');
      expect(attached.body, 'Ada, 40 minutes');
      expect(attached.pinned, isTrue);
      expect(attached.updatedAt, DateTime.utc(2026, 9, 21, 1));
    });
  });
}
