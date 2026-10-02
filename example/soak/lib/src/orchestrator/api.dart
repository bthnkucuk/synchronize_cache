import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show DataClass;
import 'package:http/http.dart' as http;
import 'package:soak/src/device/kinds.dart';

/// The CLI's own client of the backend: a user's sign-in, the `/simulate/*`
/// hooks, seeding through the sync API, and reading back everything a user
/// holds — what the convergence check compares the devices with.
final class BackendApi {
  new({required this.base, required this.user}) : _client = http.Client();

  final Uri base;
  final String user;
  final http.Client _client;
  String? _token;

  Future<String> token() async => _token ??= await login();

  Future<String> login() async {
    final response = await _client.post(
      base.replace(path: '/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'user': user}),
    );
    if (response.statusCode != 200) {
      throw StateError('Sign-in refused: ${response.statusCode}');
    }
    return _token =
        (jsonDecode(response.body) as Map<String, Object?>)['token']! as String;
  }

  Future<Map<String, String>> _headers({String? device}) async => {
    'Content-Type': 'application/json',
    'Authorization': 'Bearer ${await token()}',
    'X-Device-Id': ?device,
  };

  /// `POST /simulate/<hook>` with [body], for this user.
  Future<Map<String, Object?>> simulate(
    String hook,
    Map<String, Object?> body,
  ) async {
    final response = await _send(
      () async => _client.post(
        base.replace(path: '/simulate/$hook'),
        headers: await _headers(),
        body: jsonEncode(body),
      ),
    );
    if (response.statusCode != 200) {
      throw StateError(
        'POST /simulate/$hook answered ${response.statusCode}: '
        '${response.body}',
      );
    }
    return jsonDecode(response.body) as Map<String, Object?>;
  }

  /// A request, signed in again once when the server forgot the token (a
  /// restart).
  Future<http.Response> _send(Future<http.Response> Function() request) async {
    final response = await request();
    if (response.statusCode != 401) return response;
    await login();
    return request();
  }

  /// Writes [rows] (each a record as the wire has it) with
  /// `PUT /<kind>/<id>`, [concurrency] at a time; returns how many the
  /// server took. Rows keep the device they name (`X-Device-Id`).
  Future<int> put(
    String kind,
    List<Map<String, Object?>> rows, {
    int concurrency = 16,
    void Function(int done)? progress,
  }) async {
    var next = 0;
    var taken = 0;
    Future<void> worker() async {
      while (next < rows.length) {
        final row = rows[next++];
        final id = row['id']! as String;
        final body = Map<String, Object?>.of(row)..remove('updated_at');
        final response = await _send(
          () async => _client.put(
            base.replace(pathSegments: [kind, id]),
            headers: await _headers(device: row['device_id'] as String?),
            body: jsonEncode(body),
          ),
        );
        if (response.statusCode == 200 || response.statusCode == 201) {
          taken++;
        }
        if (taken % 5000 == 0) progress?.call(taken);
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
    return taken;
  }

  /// Every record of [kind] this user has, tombstones included, read the
  /// way a client pages: `(updated_at, id)` after the last one, 1000 at a
  /// time.
  Future<List<Map<String, dynamic>>> readAll(String kind) async {
    final rows = <Map<String, dynamic>>[];
    var since = DateTime.fromMillisecondsSinceEpoch(
      0,
      isUtc: true,
    ).toIso8601String();
    String? afterId;
    while (true) {
      final response = await _send(
        () async => _client.get(
          base.replace(
            path: '/$kind',
            queryParameters: {
              'updatedSince': since,
              'limit': '1000',
              'includeDeleted': 'true',
              'afterId': ?afterId,
            },
          ),
          headers: await _headers(),
        ),
      );
      if (response.statusCode != 200) {
        throw StateError('GET /$kind answered ${response.statusCode}');
      }
      final page = jsonDecode(response.body) as Map<String, dynamic>;
      final items = [
        for (final item in page['items']! as List<dynamic>)
          item as Map<String, dynamic>,
      ];
      rows.addAll(items);
      if (items.length < 1000) break;
      since = items.last['updated_at']! as String;
      afterId = items.last['id']! as String;
    }
    return rows;
  }

  /// What the server holds of [kind] for this user, in the form the devices
  /// report theirs: the live rows' canonical forms by id, and how many
  /// tombstones.
  Future<({Map<String, String> live, int deleted})> canonical(
    SoakKind<DataClass> kind,
  ) async {
    final live = <String, String>{};
    var deleted = 0;
    for (final row in await readAll(kind.kind)) {
      if (row['deleted_at'] != null) {
        deleted++;
        continue;
      }
      live[row['id']! as String] = kind.canonicalOfServer(row);
    }
    return (live: live, deleted: deleted);
  }

  void close() => _client.close();
}
