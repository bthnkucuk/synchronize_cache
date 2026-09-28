import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/authorized_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:docs_example/features/session/model/user_names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../helpers/fake_backend.dart';

/// Signing in: the token of a session, when it is renewed, and the client
/// that carries it on every request.
void main() {
  late FakeBackend backend;
  late AuthClient auth;

  setUp(() {
    backend = FakeBackend();
    auth = AuthClient(
      backendUrl: Uri.parse('http://backend.test'),
      client: backend.client,
    );
  });

  group('AuthClient', () {
    test('a login answers a token the server knows as that user', () async {
      final token = await auth.login('alice');

      expect(await auth.userOf(token), 'alice');
    });

    test('a logout makes the token worthless', () async {
      final token = await auth.login('alice');

      await auth.logout(token);

      expect(await auth.userOf(token), isNull);
    });

    test("a refused sign-in says why, in the server's words", () async {
      final strict = AuthClient(
        backendUrl: Uri.parse('http://backend.test'),
        client: MockClient(
          (_) async =>
              http.Response('{"error": "user must be 1-32 characters"}', 400),
        ),
      );

      await expectLater(
        strict.login('x'),
        throwsA(
          isA<AuthRefused>().having(
            (e) => e.message,
            'message',
            'user must be 1-32 characters',
          ),
        ),
      );
    });
  });

  group('UserCredentials', () {
    test('renewing signs in and keeps the token for the next '
        'request', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);
      expect(await credentials.authorization(), '');

      expect(await credentials.renew(), isTrue);

      expect(backend.tokens[credentials.token], 'alice');
      expect(await credentials.authorization(), 'Bearer ${credentials.token}');
    });

    test('a batch of 401s that arrive together signs in once', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);

      await Future.wait([for (var i = 0; i < 5; i++) credentials.renew()]);

      expect(
        backend.requests.where((r) => r.url.path == '/auth/login'),
        hasLength(1),
      );
    });

    test('a 401 about a token that was already replaced signs in no '
        'more', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);
      await credentials.renew();
      final old = credentials.token;
      await credentials.renew();

      expect(await credentials.renewAfterRejecting(old), isTrue);

      expect(
        backend.requests.where((r) => r.url.path == '/auth/login'),
        hasLength(2),
      );
    });

    test('without a connection the old token stays and the answer is '
        'no', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);
      await credentials.renew();
      final token = credentials.token;
      backend.reachable = false;

      expect(await credentials.renew(), isFalse);

      expect(credentials.token, token);
    });

    test('signing out tells the server, and forgets the token here', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);
      await credentials.renew();
      final token = credentials.token;

      await credentials.signOut();

      expect(credentials.token, isNull);
      expect(backend.tokens, isNot(contains(token)));
    });
  });

  group('AuthorizedClient', () {
    test('sends the token, and after a 401 the next request carries a new '
        'one', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);
      await credentials.renew();
      final client = AuthorizedClient(
        credentials,
        backendUrl: Uri.parse('http://backend.test'),
        inner: backend.client,
      );
      backend.tokens.remove(credentials.token);

      final refused = await client.get(
        Uri.parse('http://backend.test/attachments/n1'),
      );
      final retried = await client.get(
        Uri.parse('http://backend.test/attachments/n1'),
      );

      expect(refused.statusCode, 401);
      expect(retried.statusCode, 200);
      expect(backend.callersOf('/attachments'), [null, 'alice']);
    });

    test('without a token it sends none, and the 401 signs in', () async {
      final credentials = UserCredentials(userId: 'alice', auth: auth);
      final client = AuthorizedClient(
        credentials,
        backendUrl: Uri.parse('http://backend.test'),
        inner: backend.client,
      );

      final refused = await client.get(Uri.parse('http://backend.test/todos'));

      expect(refused.statusCode, 401);
      expect(credentials.token, isNotNull);
      expect(
        (await client.get(Uri.parse('http://backend.test/todos'))).statusCode,
        200,
      );
    });
  });

  test('a user name is what the backend makes of it, or nothing', () {
    expect(normalizeUserName(' Alice '), 'alice');
    expect(normalizeUserName('mary-jane_2'), 'mary-jane_2');
    for (final refused in ['', 'a b', '-x', 'ümit', 'x' * 33]) {
      expect(normalizeUserName(refused), isNull, reason: refused);
    }
  });
}
