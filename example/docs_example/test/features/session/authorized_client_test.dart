import 'package:docs_example/features/session/data/auth_client.dart';
import 'package:docs_example/features/session/data/authorized_client.dart';
import 'package:docs_example/features/session/data/user_credentials.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The session's client — the attachments' downloads, the lab's requests —
/// carries the user's token to the backend, and to nobody else.
///
/// App review 2026-09-28 #10: it put the token on every request, and an
/// attachment's address is whatever the note says — another device, another
/// user even, could point it anywhere, and the token went with it.
void main() {
  final backendUrl = Uri.parse('http://backend.test:8080');
  late List<http.BaseRequest> seen;
  late AuthorizedClient client;

  setUp(() async {
    seen = [];
    final inner = MockClient((request) async {
      seen.add(request);
      if (request.url.path == '/auth/login') {
        return http.Response('{"userId": "alice", "token": "t-1"}', 200);
      }
      return http.Response('ok', 200);
    });
    final credentials = UserCredentials(
      userId: 'alice',
      auth: AuthClient(backendUrl: backendUrl, client: inner),
    );
    await credentials.renew();
    client = AuthorizedClient(
      credentials,
      backendUrl: backendUrl,
      inner: inner,
    );
  });

  test('a request to the backend carries the token', () async {
    await client.get(backendUrl.resolve('/attachments/n1'));

    expect(seen.last.headers['Authorization'], 'Bearer t-1');
  });

  test('a request anywhere else does not — another host, another port, '
      'another scheme', () async {
    for (final url in [
      'http://elsewhere.test/attachments/n1',
      'http://backend.test:9090/attachments/n1',
      'https://backend.test:8080/attachments/n1',
    ]) {
      await client.get(Uri.parse(url));
      expect(
        seen.last.headers.containsKey('Authorization'),
        isFalse,
        reason: url,
      );
    }
  });
}
