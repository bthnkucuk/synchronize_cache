import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/auth/user_directory.dart';

void main() {
  late UserDirectory users;

  setUp(() => users = UserDirectory());

  group('login', () {
    test('a name is a user: the token it hands out says who it is', () {
      final credentials = users.login('alice');

      expect(credentials.userId, 'alice');
      expect(users.userOf(credentials.token), 'alice');
    });

    test('the name is trimmed and lower-cased, so "Alice " is alice', () {
      expect(users.login(' Alice ').userId, 'alice');
    });

    test('every login gets a token of its own, and both stay valid', () {
      final first = users.login('bob').token;
      final second = users.login('bob').token;

      expect(first, isNot(second));
      expect(users.userOf(first), 'bob');
      expect(users.userOf(second), 'bob');
    });

    test('a token is opaque: long, random, and nothing of the name in it', () {
      final token = users.login('carol').token;

      expect(token, hasLength(64));
      expect(token, matches(RegExp(r'^[0-9a-f]+$')));
      expect(token, isNot(contains('carol')));
    });

    for (final name in ['', '   ', 'a b', 'ümit', '-dash', 'x' * 33]) {
      test('"$name" is refused with a message that says what a name is', () {
        expect(
          () => users.login(name),
          throwsA(
            isA<InvalidUserName>().having(
              (e) => e.message,
              'message',
              contains('1-32 characters'),
            ),
          ),
        );
      });
    }
  });

  test('an unknown or missing token belongs to nobody', () {
    users.login('alice');

    expect(users.userOf(null), isNull);
    expect(users.userOf('not-a-token'), isNull);
  });

  test('a signed-out token belongs to nobody any more', () {
    final token = users.login('alice').token;

    expect(users.logout(token), isTrue);

    expect(users.userOf(token), isNull);
    expect(users.logout(token), isFalse);
  });

  group('the user the test hooks act for', () {
    test('is alice while nobody has signed in', () {
      expect(users.defaultUser, 'alice');
    });

    test('is the first user that ever signed in, and stays so', () {
      final bob = users.login('bob').token;
      users
        ..login('carol')
        ..logout(bob);

      expect(users.defaultUser, 'bob');
    });
  });

  test('optionalUser: absent is null, a name is its user id', () {
    expect(optionalUser(null), isNull);
    expect(optionalUser('Bob'), 'bob');
    expect(() => optionalUser(42), throwsA(isA<InvalidUserName>()));
    expect(() => optionalUser('not valid'), throwsA(isA<InvalidUserName>()));
  });

  group('bearerToken', () {
    test('reads the token out of "Bearer <token>", any case of the scheme', () {
      expect(bearerToken('Bearer abc'), 'abc');
      expect(bearerToken('bearer abc'), 'abc');
    });

    test('is null for anything else', () {
      expect(bearerToken(null), isNull);
      expect(bearerToken(''), isNull);
      expect(bearerToken('Bearer '), isNull);
      expect(bearerToken('Basic abc'), isNull);
    });
  });

  group('requiresSignIn', () {
    test('the sync API, the attachments and who-am-I need a token', () {
      for (final path in [
        '/todos',
        '/todos/1',
        '/notes',
        '/notes/1',
        '/attachments/1',
        '/auth/me',
        '/auth/logout',
      ]) {
        expect(requiresSignIn(Uri.parse(path)), isTrue, reason: path);
      }
    });

    test('signing in, health, the feed and the test hooks do not', () {
      for (final path in [
        '/auth/login',
        '/health',
        '/ws',
        '/reset',
        '/simulate/attach',
      ]) {
        expect(requiresSignIn(Uri.parse(path)), isFalse, reason: path);
      }
    });
  });
}
