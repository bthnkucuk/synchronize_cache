import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/change_hub.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

import '../../routes/_middleware.dart' as root_middleware;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late _MockRequestContext context;

  /// The one the middleware provides — captured from the provider, because
  /// the whole server shares a single instance and the armed simulations of
  /// this test have to be the ones the middleware reads.
  late SimulationService simulations;

  setUpAll(() {
    registerFallbackValue(TodoRepository.new);
    registerFallbackValue(NoteRepository.new);
    registerFallbackValue(AttachmentStore.new);
    registerFallbackValue(ChangeHub.new);
    registerFallbackValue(
      () => SimulationService(
        TodoRepository(),
        NoteRepository(),
        AttachmentStore(),
      ),
    );
  });

  setUp(() {
    context = _MockRequestContext();
    when(() => context.provide<TodoRepository>(any())).thenReturn(context);
    when(() => context.provide<NoteRepository>(any())).thenReturn(context);
    when(() => context.provide<AttachmentStore>(any())).thenReturn(context);
    when(() => context.provide<ChangeHub>(any())).thenReturn(context);
    when(() => context.provide<SimulationService>(any())).thenAnswer((call) {
      final create =
          call.positionalArguments.first as SimulationService Function();
      simulations = create();
      return context;
    });
  });

  /// Runs one request through the real middleware chain down to a handler
  /// that does nothing, so only the middleware's own behaviour is observed.
  Future<Response> request(String path) async {
    when(() => context.request)
        .thenReturn(Request.get(Uri.parse('http://localhost:8080$path')));
    return root_middleware.middleware((_) => Response(body: 'handled'))(
      context,
    );
  }

  tearDown(() => simulations.delayNextRequests(Duration.zero, count: 0));

  test('an attachment download gets the same CORS headers as a pull', () async {
    // The web app fetches the attachment itself, from another origin than the
    // one it was served from; without these the browser never hands it over.
    final attachment = await request('/attachments/note-1');
    final pull = await request('/notes');

    expect(attachment.headers['Access-Control-Allow-Origin'], '*');
    expect(
      attachment.headers['Access-Control-Allow-Methods'],
      pull.headers['Access-Control-Allow-Methods'],
    );
    expect(
      attachment.headers['Access-Control-Allow-Headers'],
      pull.headers['Access-Control-Allow-Headers'],
    );
  });

  group('an armed delay', () {
    test('without a target is left alone by an attachment download', () async {
      await request('/health');
      simulations.delayNextRequests(const Duration(seconds: 6));

      await request('/attachments/note-1');

      expect(
        simulations.takeDelay(DelayTarget.api),
        const Duration(seconds: 6),
      );
    });

    test('without a target is consumed by a pull', () async {
      await request('/health');
      simulations.delayNextRequests(Duration.zero);

      await request('/notes');

      expect(simulations.takeDelay(DelayTarget.api), Duration.zero);
      expect(simulations.takeDelay(DelayTarget.attachments), Duration.zero);
    });

    test('for attachments is left alone by a pull', () async {
      await request('/health');
      simulations.delayNextRequests(
        const Duration(seconds: 6),
        target: DelayTarget.attachments,
      );

      await request('/notes');
      await request('/todos/todo-1');

      expect(
        simulations.takeDelay(DelayTarget.attachments),
        const Duration(seconds: 6),
      );
    });

    test('for attachments is consumed by a download', () async {
      await request('/health');
      simulations.delayNextRequests(
        const Duration(milliseconds: 20),
        target: DelayTarget.attachments,
      );

      final waited = Stopwatch()..start();
      await request('/attachments/note-1');
      waited.stop();

      expect(
        waited.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 20)),
      );
      expect(simulations.takeDelay(DelayTarget.attachments), Duration.zero);
    });
  });
}
