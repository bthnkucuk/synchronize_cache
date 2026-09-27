import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';

import '../../routes/auth/login.dart' as login;
import '../../routes/auth/logout.dart' as logout;
import '../../routes/auth/me.dart' as me;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late UserDirectory users;
  late _MockRequestContext context;

  setUp(() {
    users = UserDirectory();
    context = _MockRequestContext();
    when(() => context.read<UserDirectory>()).thenReturn(users);
  });

  Future<Map<String, dynamic>> json(Response response) async =>
      jsonDecode(await response.body()) as Map<String, dynamic>;

  group('POST /auth/login', () {
    Future<Response> post(String body) {
      when(() => context.request).thenReturn(
        Request.post(Uri.parse('http://localhost/auth/login'), body: body),
      );
      return login.onRequest(context);
    }

    test('answers the user id and an opaque token that says so', () async {
      final response = await post(jsonEncode({'user': 'Alice'}));

      expect(response.statusCode, HttpStatus.ok);
      final body = await json(response);
      expect(body['userId'], 'alice');
      expect(users.userOf(body['token'] as String), 'alice');
    });

    test(
      'refuses a missing or unusable name with 400 and the reason',
      () async {
        for (final body in ['{}', '{"user": 7}', '{"user": "a b"}', 'nope']) {
          final response = await post(body);

          expect(response.statusCode, HttpStatus.badRequest, reason: body);
          expect((await json(response))['error'], isNotEmpty, reason: body);
        }
      },
    );

    test('is POST only', () async {
      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/auth/login')));

      expect((await login.onRequest(context)).statusCode, 405);
    });
  });

  test('GET /auth/me names the caller the middleware found', () async {
    when(() => context.read<AuthenticatedUser>())
        .thenReturn(const AuthenticatedUser('bob'));
    when(() => context.request)
        .thenReturn(Request.get(Uri.parse('http://localhost/auth/me')));

    final response = me.onRequest(context);

    expect(response.statusCode, HttpStatus.ok);
    expect(await json(response), {'userId': 'bob'});
  });

  test('POST /auth/logout signs the token it is made with out, and only '
      'that one', () async {
    final signedOut = users.login('alice').token;
    final other = users.login('alice').token;
    when(() => context.request).thenReturn(
      Request.post(
        Uri.parse('http://localhost/auth/logout'),
        headers: {'Authorization': 'Bearer $signedOut'},
      ),
    );

    final response = logout.onRequest(context);

    expect(response.statusCode, HttpStatus.noContent);
    expect(users.userOf(signedOut), isNull);
    expect(users.userOf(other), 'alice');
  });
}
