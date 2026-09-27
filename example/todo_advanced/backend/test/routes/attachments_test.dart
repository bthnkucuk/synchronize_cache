import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/models/note.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

import '../../routes/attachments/[id].dart' as attachments_id;
import '../../routes/notes/index.dart' as notes_index;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late AttachmentStore attachments;
  late NoteRepository notes;
  late SimulationService simulationService;
  late _MockRequestContext context;

  setUp(() {
    attachments = AttachmentStore();
    notes = NoteRepository();
    simulationService = SimulationService(TodoRepository(), notes, attachments);
    context = _MockRequestContext();
    when(() => context.read<AttachmentStore>()).thenReturn(attachments);
    when(() => context.read<NoteRepository>()).thenReturn(notes);
    when(() => context.read<SimulationService>()).thenReturn(simulationService);
    when(() => context.read<AuthenticatedUser>())
        .thenReturn(const AuthenticatedUser('alice'));
    // The note an attachment belongs to: alice's, like the caller.
    notes.create(
      Note(
        id: 'note-1',
        userId: 'alice',
        title: 'Interview',
        updatedAt: DateTime.utc(2026),
      ),
    );
  });

  Response download(String id) {
    when(() => context.request).thenReturn(
      Request.get(Uri.parse('http://localhost:8080/attachments/$id')),
    );
    return attachments_id.onRequest(context, id);
  }

  group('GET /attachments/:id', () {
    test('answers with the stored text as plain text', () async {
      attachments.put('note-1', 'The transcript of the interview.');

      final response = download('note-1');

      expect(response.statusCode, HttpStatus.ok);
      expect(await response.body(), 'The transcript of the interview.');
      expect(response.headers['content-type'], 'text/plain; charset=utf-8');
    });

    test('keeps a UTF-8 text readable', () async {
      attachments.put('note-1', 'Görüşme kaydı — 40 dakika');

      final response = download('note-1');

      expect(await response.body(), 'Görüşme kaydı — 40 dakika');
    });

    test('is 404 when nothing was attached under that id', () async {
      final response = download('note-1');

      expect(response.statusCode, HttpStatus.notFound);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'Attachment not found');
    });

    test('is 405 for anything but GET', () async {
      when(() => context.request).thenReturn(
        Request.delete(Uri.parse('http://localhost:8080/attachments/note-1')),
      );

      expect(attachments_id.onRequest(context, 'note-1').statusCode, 405);
    });
  });

  group('with fail_attachments armed', () {
    test('the download fails exactly as often as it was armed', () async {
      attachments.put('note-1', 'The transcript.');
      simulationService.failNextAttachments(
        user: 'alice',
        status: 503,
        count: 2,
      );

      expect(download('note-1').statusCode, 503);
      expect(download('note-1').statusCode, 503);
      expect(download('note-1').statusCode, HttpStatus.ok);
    });

    test('a download of an id that does not exist fails too', () async {
      simulationService.failNextAttachments(user: 'alice', status: 503);

      // The outage is the server's, not the document's: an armed failure
      // covers every download, so a scenario does not have to line up the
      // ids of the requests the client happens to make.
      expect(download('never-uploaded').statusCode, 503);
      expect(download('never-uploaded').statusCode, HttpStatus.notFound);
    });

    test('a pull is not touched by it, and does not use up a slot', () async {
      attachments.put('note-1', 'The transcript.');
      simulationService.failNextAttachments(user: 'alice', status: 503);

      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost:8080/notes')));
      final pull = await notes_index.onRequest(context);
      expect(pull.statusCode, HttpStatus.ok);

      expect(download('note-1').statusCode, 503);
    });
  });

  test('a download consumes nothing that was armed for the sync API', () async {
    attachments.put('note-1', 'The transcript.');
    simulationService
      ..failNextWrites(user: 'alice', status: 401)
      ..failListsAfter(user: 'alice', after: 0)
      ..answerNextListsWithEmptyPage(user: 'alice')
      ..delayNextRequests(const Duration(seconds: 6), user: 'alice');

    expect(download('note-1').statusCode, HttpStatus.ok);

    expect(simulationService.takeWriteFailure(user: 'alice'), 401);
    expect(simulationService.takeListFailure(user: 'alice'), 503);
    expect(simulationService.takeEmptyPage(user: 'alice'), isTrue);
    expect(
      simulationService.takeDelay(DelayTarget.api, user: 'alice'),
      const Duration(seconds: 6),
    );
  });
}
