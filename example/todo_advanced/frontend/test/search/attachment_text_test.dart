import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/search/attachment_text.dart';

/// The one part of indexing that leaves the device, and the rule that decides
/// whether a failure costs the note a retry from its budget.
void main() {
  Note note({String? attachmentUrl}) => Note(
    id: 'n1',
    title: 'Marble hearing',
    attachmentUrl: attachmentUrl,
    updatedAt: DateTime.utc(2026),
  );

  group('downloading', () {
    test('a note without an attachment has no text and asks nobody', () async {
      var called = false;
      final client = MockClient((_) async {
        called = true;
        return http.Response('', 200);
      });

      expect(await attachmentText(note(), client: client), '');
      expect(called, isFalse);
    });

    test('the body is decoded as UTF-8, whatever the header says', () async {
      final client = MockClient(
        (_) async => http.Response.bytes(
          utf8.encode('şehir ışık'),
          200,
          headers: {'content-type': 'text/plain'},
        ),
      );

      expect(
        await attachmentText(
          note(attachmentUrl: 'http://example.test/a'),
          client: client,
        ),
        'şehir ışık',
      );
    });

    test('a status that is not 200 throws, carrying the status', () async {
      final client = MockClient((_) async => http.Response('gone', 410));

      await expectLater(
        attachmentText(
          note(attachmentUrl: 'http://example.test/a'),
          client: client,
        ),
        throwsA(
          isA<AttachmentUnavailable>()
              .having((e) => e.status, 'status', 410)
              .having((e) => e.noteId, 'noteId', 'n1'),
        ),
      );
    });

    test('a request that hangs gives up after the timeout', () async {
      final client = MockClient(
        (_) => Future.delayed(
          const Duration(seconds: 5),
          () => http.Response('', 200),
        ),
      );

      await expectLater(
        attachmentText(
          note(attachmentUrl: 'http://example.test/a'),
          client: client,
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('isTransientAttachmentFailure', () {
    test('what the conditions are to blame for is worth another try', () {
      for (final error in [
        http.ClientException('connection closed'),
        TimeoutException('too slow'),
        const AttachmentUnavailable('n1', 503),
        const AttachmentUnavailable('n1', 429),
        const AttachmentUnavailable('n1', 408),
        // Not there *yet*: another device writes the address the moment an
        // upload starts.
        const AttachmentUnavailable('n1', 404),
        // The sign-in expired; the next attempt carries a new token.
        const AttachmentUnavailable('n1', 401),
      ]) {
        expect(
          isTransientAttachmentFailure(error),
          isTrue,
          reason: '$error should not cost the note an attempt',
        );
      }
    });

    test('a request the server will keep refusing spends the budget', () {
      for (final error in [
        const AttachmentUnavailable('n1', 400),
        const AttachmentUnavailable('n1', 403),
        const AttachmentUnavailable('n1', 410),
        StateError('something else entirely'),
      ]) {
        expect(
          isTransientAttachmentFailure(error),
          isFalse,
          reason: '$error should bring the note closer to stuck',
        );
      }
    });
  });
}
