import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';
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

  /// The server's user directory, captured the same way.
  late UserDirectory users;

  /// A valid token of alice's, for the requests that need one.
  late String token;

  /// Who the middleware told the routes the caller is, per request.
  AuthenticatedUser? caller;

  /// Whether the request reached the handler behind the middleware.
  late bool handled;

  setUpAll(() {
    registerFallbackValue(UserDirectory.new);
    registerFallbackValue(() => const AuthenticatedUser('fallback'));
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
    when(() => context.provide<UserDirectory>(any())).thenAnswer((call) {
      final create = call.positionalArguments.first as UserDirectory Function();
      users = create();
      return context;
    });
    when(() => context.provide<AuthenticatedUser>(any())).thenAnswer((call) {
      final create =
          call.positionalArguments.first as AuthenticatedUser Function();
      caller = create();
      return context;
    });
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
  ///
  /// Sent with alice's token unless [signedIn] is false or [authorization]
  /// says otherwise: the tests about delays have to get past the sign-in
  /// check to reach the delay middleware.
  Future<Response> request(
    String path, {
    String method = 'GET',
    String? authorization,
    bool signedIn = true,
  }) async {
    caller = null;
    handled = false;
    final header = authorization ?? (signedIn ? 'Bearer $token' : null);
    when(() => context.request).thenReturn(
      Request(
        method,
        Uri.parse('http://localhost:8080$path'),
        headers: {'Authorization': ?header},
      ),
    );
    return root_middleware.middleware((_) {
      handled = true;
      return Response(body: 'handled');
    })(context);
  }

  setUp(() async {
    // One request to capture the directory, then a real sign-in.
    await request('/health', signedIn: false);
    token = users.login('alice').token;
  });

  tearDown(() {
    simulations
      ..delayNextRequests(Duration.zero, count: 0)
      ..failNextWrites(status: 503, count: 0);
  });

  group('signing in', () {
    for (final path in ['/todos', '/notes/note-1', '/attachments/note-1']) {
      test('$path without a token is refused with 401, and says how to sign '
          'in', () async {
        final response = await request(path, signedIn: false);

        expect(response.statusCode, 401);
        expect(handled, isFalse);
        expect(response.headers['WWW-Authenticate'], 'Bearer');
        final body = jsonDecode(await response.body()) as Map<String, dynamic>;
        expect(body['error'], contains('POST /auth/login'));
        // Still readable from the web app on another origin.
        expect(response.headers['Access-Control-Allow-Origin'], '*');
      });
    }

    test('a token that was signed out is refused like a missing one', () async {
      final old = users.login('alice').token;
      users.logout(old);

      final response = await request('/todos', authorization: 'Bearer $old');

      expect(response.statusCode, 401);
      expect(handled, isFalse);
    });

    test('a valid token reaches the route as its user', () async {
      final bob = users.login('bob').token;

      final response = await request('/notes', authorization: 'Bearer $bob');

      expect(response.statusCode, 200);
      expect(handled, isTrue);
      expect(caller?.id, 'bob');
    });

    test('the scheme is not case-sensitive, the token is', () async {
      final lower = await request('/todos', authorization: 'bearer $token');
      expect(lower.statusCode, 200);

      final wrongCase = await request(
        '/todos',
        authorization: 'Bearer ${token.toUpperCase()}',
      );
      expect(wrongCase.statusCode, 401);
    });

    test('a refused request consumes no armed delay and no armed '
        'failure', () async {
      simulations
        ..delayNextRequests(const Duration(seconds: 6))
        ..failNextWrites(status: 503);

      final response = await request(
        '/todos/todo-1',
        method: 'PUT',
        signedIn: false,
      );

      expect(response.statusCode, 401);
      expect(
        simulations.takeDelay(DelayTarget.api),
        const Duration(seconds: 6),
      );
      expect(simulations.takeWriteFailure('todo-1'), 503);
    });

    for (final path in [
      '/health',
      '/ws',
      '/reset',
      '/auth/login',
      '/simulate/edit_note',
    ]) {
      test('$path needs no token', () async {
        final response = await request(path, method: 'POST', signedIn: false);

        expect(handled, isTrue, reason: '${response.statusCode}');
      });
    }

    for (final path in ['/auth/me', '/auth/logout']) {
      test('$path needs a token', () async {
        final response = await request(path, signedIn: false);

        expect(response.statusCode, 401);
      });
    }

    test('a preflight needs no token', () async {
      final response = await request(
        '/todos',
        method: 'OPTIONS',
        signedIn: false,
      );

      expect(response.statusCode, 204);
    });
  });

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
