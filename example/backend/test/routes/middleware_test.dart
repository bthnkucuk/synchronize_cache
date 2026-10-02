import 'dart:convert';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/auth/user_directory.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/case_record_repository.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/change_hub.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/services/socket_io_feed.dart';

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

  /// Who the middleware told the routes the caller is, per request — on a
  /// path that needs a token.
  AuthenticatedUser? caller;

  /// Whose token the request carried, on any path: what the delay and the
  /// hooks read.
  AuthenticatedUser? known;

  /// Whether the request reached the handler behind the middleware.
  late bool handled;

  setUpAll(() {
    registerFallbackValue(UserDirectory.new);
    registerFallbackValue(() => const AuthenticatedUser('fallback'));
    registerFallbackValue(TodoRepository.new);
    registerFallbackValue(NoteRepository.new);
    registerFallbackValue(AttachmentStore.new);
    registerFallbackValue(CaseRecords.new);
    registerFallbackValue(ChangeHub.new);
    registerFallbackValue(SocketIoFeed.new);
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
    when(() => context.provide<AuthenticatedUser?>(any())).thenAnswer((call) {
      final create =
          call.positionalArguments.first as AuthenticatedUser? Function();
      known = create();
      return context;
    });
    // The middlewares behind the sign-in check read what it provided.
    when(() => context.read<AuthenticatedUser>()).thenAnswer((_) => caller!);
    when(() => context.read<AuthenticatedUser?>()).thenAnswer((_) => known);
    when(() => context.provide<TodoRepository>(any())).thenReturn(context);
    when(() => context.provide<NoteRepository>(any())).thenReturn(context);
    when(() => context.provide<AttachmentStore>(any())).thenReturn(context);
    when(() => context.provide<CaseRecords>(any())).thenReturn(context);
    when(() => context.provide<ChangeHub>(any())).thenReturn(context);
    when(() => context.provide<SocketIoFeed>(any())).thenReturn(context);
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
    known = null;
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
    for (final user in ['alice', 'bob']) {
      simulations.resetUser(user);
    }
  });

  group('signing in', () {
    for (final path in [
      '/todos',
      '/notes/note-1',
      '/attachments/note-1',
      // The conflict-strategy cases' kinds are users' data like the todos.
      '/tags',
      '/preferences/prefs-a',
      '/progress',
      '/counters/tally-water',
    ]) {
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
        ..delayNextRequests(const Duration(seconds: 6), user: 'alice')
        ..failNextWrites(user: 'alice', status: 503);

      final response = await request(
        '/todos/todo-1',
        method: 'PUT',
        signedIn: false,
      );

      expect(response.statusCode, 401);
      expect(
        simulations.takeDelay(DelayTarget.api, user: 'alice'),
        const Duration(seconds: 6),
      );
      expect(
        simulations.takeWriteFailure(user: 'alice', entityId: 'todo-1'),
        503,
      );
    });

    for (final path in [
      '/health',
      '/ws',
      '/reset',
      '/auth/login',
      '/simulate/edit_note',
      '/simulate/edit',
      '/simulate/seed',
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

    // A browser sends no request whose headers the preflight did not allow:
    // a creation of the web app carries `If-None-Match: *`.
    test('a preflight allows every header RestTransport sends', () async {
      final response = await request(
        '/todos',
        method: 'OPTIONS',
        signedIn: false,
      );

      final allowed = [
        for (final header
            in response.headers['Access-Control-Allow-Headers']!.split(','))
          header.trim().toLowerCase(),
      ];
      expect(allowed, containsAll(['authorization', 'content-type', 'accept']));
      expect(
        allowed,
        containsAll([
          'x-idempotency-key',
          'x-force-update',
          'x-force-delete',
          'if-match',
          'if-none-match',
        ]),
      );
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

  test('a browser may read Retry-After, Date and ETag of every answer — the '
      'headers RestTransport reads', () async {
    // docs/backend-transport.md: "In a browser the client can read
    // Retry-After, Date and ETag only when your server lists them in
    // Access-Control-Expose-Headers." Found by the conformance kit.
    for (final response in [
      await request('/todos'),
      await request('/todos', signedIn: false),
    ]) {
      final exposed = {
        for (final name
            in response.headers['Access-Control-Expose-Headers']!.split(','))
          name.trim().toLowerCase(),
      };
      expect(exposed, containsAll(['retry-after', 'date', 'etag']));
    }
  });

  // Two people on one demo backend: what one of them arms is theirs.
  group('an armed simulation belongs to whoever armed it', () {
    test('another user\'s requests neither wait for it nor use it '
        'up', () async {
      final bob = users.login('bob').token;
      simulations.delayNextRequests(const Duration(seconds: 6), user: 'alice');

      final waited = Stopwatch()..start();
      await request('/todos', authorization: 'Bearer $bob');

      expect(waited.elapsed, lessThan(const Duration(seconds: 1)));
      expect(
        simulations.takeDelay(DelayTarget.api, user: 'alice'),
        const Duration(seconds: 6),
      );
    });

    test('alice\'s failing writes fail hers, not bob\'s', () async {
      final bob = users.login('bob').token;
      simulations.failNextWrites(user: 'alice', status: 503, count: 2);

      final his = await request(
        '/todos/todo-1',
        method: 'PUT',
        authorization: 'Bearer $bob',
      );
      expect(his.statusCode, 200);
      expect(handled, isTrue);

      final hers = await request('/todos/todo-1', method: 'PUT');
      expect(hers.statusCode, 503);
      expect(handled, isFalse);
      expect(simulations.armedFor('alice')['fail_writes']?['requests'], 1);
    });

    test('a health probe with her token takes her delay; one without a '
        'token is nobody\'s', () async {
      simulations.delayNextRequests(Duration.zero, user: 'alice', count: 2);

      await request('/health', signedIn: false);
      expect(simulations.armedFor('alice')['delay']?['requests'], 2);

      await request('/health');
      expect(simulations.armedFor('alice')['delay']?['requests'], 1);
    });

    test('a hook with a token acts for its user; a stale token is refused '
        'as on the sync API', () async {
      await request('/simulate/state');
      expect(handled, isTrue);
      expect(known?.id, 'alice');

      final stale = users.login('alice').token;
      users.logout(stale);
      final refused = await request(
        '/simulate/fail_writes',
        method: 'POST',
        authorization: 'Bearer $stale',
      );
      expect(refused.statusCode, 401);
      expect(handled, isFalse);
    });

    test('a stale token does not stop a health probe', () async {
      final stale = users.login('alice').token;
      users.logout(stale);

      await request('/health', authorization: 'Bearer $stale');

      expect(handled, isTrue);
      expect(known, isNull);
    });
  });

  group('an armed delay', () {
    test('without a target is left alone by an attachment download', () async {
      await request('/health');
      simulations.delayNextRequests(const Duration(seconds: 6), user: 'alice');

      await request('/attachments/note-1');

      expect(
        simulations.takeDelay(DelayTarget.api, user: 'alice'),
        const Duration(seconds: 6),
      );
    });

    test('without a target is consumed by a pull', () async {
      await request('/health');
      simulations.delayNextRequests(Duration.zero, user: 'alice');

      await request('/notes');

      expect(
        simulations.takeDelay(DelayTarget.api, user: 'alice'),
        Duration.zero,
      );
      expect(
        simulations.takeDelay(DelayTarget.attachments, user: 'alice'),
        Duration.zero,
      );
    });

    test('for attachments is left alone by a pull', () async {
      await request('/health');
      simulations.delayNextRequests(
        const Duration(seconds: 6),
        user: 'alice',
        target: DelayTarget.attachments,
      );

      await request('/notes');
      await request('/todos/todo-1');

      expect(
        simulations.takeDelay(DelayTarget.attachments, user: 'alice'),
        const Duration(seconds: 6),
      );
    });

    test('for attachments is consumed by a download', () async {
      await request('/health');
      simulations.delayNextRequests(
        const Duration(milliseconds: 20),
        user: 'alice',
        target: DelayTarget.attachments,
      );

      final waited = Stopwatch()..start();
      await request('/attachments/note-1');
      waited.stop();

      expect(
        waited.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 20)),
      );
      expect(
        simulations.takeDelay(DelayTarget.attachments, user: 'alice'),
        Duration.zero,
      );
    });
  });
}
