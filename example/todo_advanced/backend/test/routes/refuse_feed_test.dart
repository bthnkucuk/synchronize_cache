import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:web_socket_channel/io.dart';

import '../../routes/simulate/refuse_feed.dart' as simulate_refuse_feed;
import '../../routes/simulate/state.dart' as simulate_state;
import '../../routes/ws.dart' as ws;

class _MockRequestContext extends Mock implements RequestContext {}

/// `POST /simulate/refuse_feed` (QA round 3's N12): the caller's next live
/// feed handshakes are refused with `4401`, as a token the server forgot is
/// — the token itself stays good — so the app's reading of a refused feed
/// (sign in again, connect at once) can be seen without a REST call
/// renewing the token first.
void main() {
  late SimulationService simulation;
  late UserDirectory users;

  setUp(() {
    users = UserDirectory();
    simulation = SimulationService(
      TodoRepository(),
      NoteRepository(),
      AttachmentStore(),
    );
  });

  group('the hook', () {
    late _MockRequestContext context;

    setUp(() {
      context = _MockRequestContext();
      when(() => context.read<SimulationService>()).thenReturn(simulation);
      when(() => context.read<UserDirectory>()).thenReturn(users);
      when(() => context.read<AuthenticatedUser?>())
          .thenReturn(const AuthenticatedUser('alice'));
    });

    Future<Response> post(Object? body) {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/simulate/refuse_feed'),
          body: body == null ? '' : jsonEncode(body),
        ),
      );
      return simulate_refuse_feed.onRequest(context);
    }

    Future<Map<String, dynamic>> armed() async {
      when(
        () => context.request,
      ).thenReturn(Request.get(Uri.parse('http://localhost/simulate/state')));
      final response = simulate_state.onRequest(context);
      final json = jsonDecode(await response.body()) as Map<String, dynamic>;
      return (json['armed'] as Map).cast<String, dynamic>();
    }

    test('arms the caller\'s next handshake by default, says so in the '
        'state, and is used up by one handshake', () async {
      final response = await post(null);
      expect(response.statusCode, 200);
      expect(jsonDecode(await response.body()), {
        'message': 'Live feed refused for the next 1 handshake(s)',
        'user': 'alice',
        'handshakes': 1,
      });
      expect(await armed(), {
        'refuse_feed': {'handshakes': 1},
      });

      expect(simulation.takeFeedRefusal(user: 'bob'), isFalse);
      expect(simulation.takeFeedRefusal(user: 'alice'), isTrue);
      expect(simulation.takeFeedRefusal(user: 'alice'), isFalse);
      expect(await armed(), isEmpty);
    });

    test('handshakes: 0 disarms it; a count out of range, or another method, '
        'is refused', () async {
      await post({'handshakes': 3});
      expect((await post({'handshakes': 0})).statusCode, 200);
      expect(await armed(), isEmpty);

      expect((await post({'handshakes': 11})).statusCode, 400);
      expect((await post({'handshakes': -1})).statusCode, 400);
      expect((await post({'handshakes': 'two'})).statusCode, 400);

      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/simulate/refuse_feed')),
      );
      expect((await simulate_refuse_feed.onRequest(context)).statusCode, 405);
    });
  });

  group('the feed', () {
    late HttpServer server;
    late ChangeHub hub;

    setUp(() async {
      hub = ChangeHub();
      final handler = const Pipeline()
          .addMiddleware(provider<ChangeHub>((_) => hub))
          .addMiddleware(provider<UserDirectory>((_) => users))
          .addMiddleware(provider<SimulationService>((_) => simulation))
          .addHandler(ws.onRequest);
      server = await serve(handler, InternetAddress.loopbackIPv4, 0);
    });

    tearDown(() => server.close(force: true));

    /// Opens the feed with [token], and says how it went: the close code,
    /// or `null` with the greeting it heard.
    Future<({int? closeCode, Object? greeting})> connect(String token) async {
      final channel = IOWebSocketChannel.connect(
        Uri(
          scheme: 'ws',
          host: InternetAddress.loopbackIPv4.address,
          port: server.port,
          path: '/ws',
          queryParameters: {'token': token},
        ),
      );
      await channel.ready;
      final first = Completer<Object?>();
      channel.stream.listen(
        (frame) {
          if (!first.isCompleted) first.complete(jsonDecode(frame as String));
        },
        onDone: () {
          if (!first.isCompleted) first.complete(null);
        },
      );
      final greeting = await first.future.timeout(const Duration(seconds: 3));
      final closeCode = greeting == null ? channel.closeCode : null;
      await channel.sink.close();
      return (closeCode: closeCode, greeting: greeting);
    }

    test("the armed handshakes of the caller are closed with 4401 at once; "
        "the next one — same token — connects; another user's never is "
        'refused', () async {
      final alice = users.login('alice');
      final bob = users.login('bob');
      simulation.refuseNextFeeds(user: 'alice', count: 2);

      expect((await connect(alice.token)).closeCode, 4401);
      expect((await connect(bob.token)).greeting, {
        'type': 'hello',
        'clients': 1,
      });
      expect((await connect(alice.token)).closeCode, 4401);
      expect(
        (await connect(alice.token)).greeting,
        containsPair('type', 'hello'),
        reason: 'the token is still good',
      );
      expect(users.userOf(alice.token), 'alice');
    });
  });
}
