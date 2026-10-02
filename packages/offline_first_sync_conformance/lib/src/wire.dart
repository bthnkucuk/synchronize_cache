import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The longest body a report shows of a request or a response; the rest is
/// cut, and said so. The exchange itself keeps the whole body.
const maxShownBody = 4096;

/// [body] cut to [maxShownBody] characters, saying so.
String shownBody(String body) => body.length <= maxShownBody
    ? body
    : '${body.substring(0, maxShownBody)}… (${body.length} characters, cut)';

/// One request the kit sent, and what came back — or why nothing did.
@immutable
final class Exchange {
  const Exchange({
    required this.method,
    required this.url,
    required this.requestHeaders,
    this.requestBody,
    this.status,
    this.responseHeaders = const {},
    this.responseBody = '',
    this.error,
    required this.took,
  });

  final String method;
  final Uri url;
  final Map<String, String> requestHeaders;
  final String? requestBody;

  /// The status, or null when no answer came ([error] says why).
  final int? status;

  /// The response's headers, their names in lower case.
  final Map<String, String> responseHeaders;
  final String responseBody;
  final String? error;
  final Duration took;

  /// Whether the server answered at all.
  bool get answered => status != null;

  /// Whether the answer is a `2xx`.
  bool get ok => status != null && status! >= 200 && status! < 300;

  /// The response header [name], in any case.
  String? header(String name) => responseHeaders[name.toLowerCase()];

  /// The body as JSON, or null when it is not JSON.
  Object? get json {
    if (responseBody.trim().isEmpty) return null;
    try {
      return jsonDecode(responseBody);
    } on FormatException {
      return null;
    }
  }

  /// The body when it is a JSON object.
  Map<String, Object?>? get object => switch (json) {
    final Map<String, Object?> map => map,
    _ => null,
  };

  /// `PUT /todos/conformance-…` — the path and the query, as sent.
  String get requestLine =>
      '$method ${url.path.isEmpty ? '/' : url.path}'
      '${url.hasQuery ? '?${url.query}' : ''}';

  /// `409 {"error":"conflict",…}` — the status and the start of the body.
  String get statusLine {
    if (status == null) return 'no answer ($error)';
    final body = responseBody.replaceAll(RegExp(r'\s+'), ' ').trim();
    return body.isEmpty
        ? '$status (no body)'
        : '$status ${body.length > 160 ? '${body.substring(0, 160)}…' : body}';
  }

  /// The same request as a `curl` command. The token is never written out:
  /// the `Authorization` header reads [tokenVariable] from the shell.
  String curl({String tokenVariable = 'CONFORMANCE_TOKEN'}) {
    String quote(String value) => "'${value.replaceAll("'", r"'\''")}'";
    final parts = <String>['curl -sS -i'];
    if (method != 'GET') parts.add('-X $method');
    parts.add(quote(url.toString()));
    for (final MapEntry(:key, :value) in requestHeaders.entries) {
      if (key.toLowerCase() == 'authorization') {
        final scheme = value.contains(' ') ? value.split(' ').first : '';
        parts.add(
          scheme.isEmpty
              ? '-H "Authorization: \$$tokenVariable"'
              : '-H "Authorization: $scheme \$$tokenVariable"',
        );
      } else {
        parts.add('-H ${quote('$key: $value')}');
      }
    }
    final body = requestBody;
    if (body != null && body.isNotEmpty) parts.add('--data-raw ${quote(body)}');
    return parts.join(' ');
  }

  Map<String, Object?> toJson() => {
    'request': {
      'method': method,
      'url': url.toString(),
      'headers': {
        for (final MapEntry(:key, :value) in requestHeaders.entries)
          key: key.toLowerCase() == 'authorization' ? '<redacted>' : value,
      },
      'body': ?(requestBody == null ? null : shownBody(requestBody!)),
    },
    'response': status == null
        ? {'error': error}
        : {
            'status': status,
            'headers': responseHeaders,
            'body': shownBody(responseBody),
          },
    'tookMs': took.inMilliseconds,
  };
}

/// The kit's HTTP: the requests of the contract, built and sent as
/// `RestTransport` builds and sends them — the same URLs (an id is one
/// percent-encoded path segment below the kind), the same headers
/// (`Accept`, `Content-Type`, `Authorization` on every request) — each one
/// recorded as an [Exchange].
final class Wire {
  Wire({
    required this.base,
    required this.authorization,
    required this.kind,
    required this._client,
    this.device,
    this.timeout = const Duration(seconds: 15),
  });

  final Uri base;
  final String authorization;
  final String kind;

  /// The `X-Device-Id` of every write, when the run names one.
  final String? device;
  final Duration timeout;
  final http.Client _client;

  /// Every exchange of the run so far, in order.
  final List<Exchange> exchanges = [];

  /// Told of every exchange as it completes — the CLI's `--verbose`.
  void Function(Exchange exchange)? onExchange;

  /// The collection of the kind: `/todos`.
  Uri collection([Map<String, String>? query]) =>
      resolve(kind.split('/'), query);

  /// One record of the kind: `/todos/<id>`, the id one path segment.
  Uri entity(String id, [Map<String, String>? query]) =>
      resolve([...kind.split('/'), id], query);

  /// A path below the base: `health`, `batch`, a hook's.
  Uri path(String path, [Map<String, String>? query]) =>
      resolve(path.split('/'), query);

  /// RestTransport's own resolution: the base's segments, then [segments],
  /// each encoded as one path segment; the base's query kept.
  Uri resolve(List<String> segments, Map<String, String>? query) {
    final parameters = {...base.queryParameters, ...?query};
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((segment) => segment.isNotEmpty),
        ...segments.where((segment) => segment.isNotEmpty),
      ],
      queryParameters: parameters.isEmpty ? null : parameters,
    );
  }

  /// RestTransport's headers, with [authorizationOverride] instead of the
  /// run's when given (an empty string sends none).
  Map<String, String> headers({String? authorizationOverride}) {
    final auth = authorizationOverride ?? authorization;
    return {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (auth.isNotEmpty) 'Authorization': auth,
    };
  }

  /// Sends one request and records it. Never throws: no answer is an
  /// exchange whose [Exchange.error] says why.
  Future<Exchange> send(
    String method,
    Uri url, {
    Map<String, String>? headers,
    String? body,
  }) async {
    final sent = headers ?? this.headers();
    final watch = Stopwatch()..start();
    Exchange exchange;
    try {
      final request = http.Request(method, url)..headers.addAll(sent);
      if (body != null) request.body = body;
      final response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      ).timeout(timeout);
      exchange = Exchange(
        method: method,
        url: url,
        requestHeaders: sent,
        requestBody: body,
        status: response.statusCode,
        responseHeaders: {
          for (final MapEntry(:key, :value) in response.headers.entries)
            key.toLowerCase(): value,
        },
        responseBody: _decoded(response),
        took: watch.elapsed,
      );
    } on Object catch (error) {
      exchange = Exchange(
        method: method,
        url: url,
        requestHeaders: sent,
        requestBody: body,
        error: error is TimeoutException
            ? 'no answer within ${timeout.inSeconds} s'
            : '$error',
        took: watch.elapsed,
      );
    }
    record(exchange);
    return exchange;
  }

  /// Adds [exchange] to the run's — one the real client made.
  void record(Exchange exchange) {
    exchanges.add(exchange);
    onExchange?.call(exchange);
  }

  /// `GET /<kind>?updatedSince=…&limit=…&includeDeleted=…[&pageToken][&afterId]`
  /// — the parameters in RestTransport's order.
  Future<Exchange> pull({
    required String since,
    String? afterId,
    String? pageToken,
    int limit = 50,
    bool includeDeleted = true,
  }) => send(
    'GET',
    collection({
      'updatedSince': since,
      'limit': '$limit',
      'includeDeleted': includeDeleted ? 'true' : 'false',
      'pageToken': ?pageToken,
      'afterId': ?afterId,
    }),
  );

  /// `GET /<kind>/<id>`.
  Future<Exchange> get(String id) => send('GET', entity(id));

  /// `PUT /<kind>/<id>` with [body] (the `_baseUpdatedAt` in it, when it has
  /// one), the key [key], and `X-Force-Update: true` when [force].
  Future<Exchange> put(
    String id,
    Map<String, Object?> body, {
    required String key,
    bool force = false,
    String? ifMatch,
    String? deviceId,
  }) => send(
    'PUT',
    entity(id),
    headers: {
      ...headers(),
      'If-Match': ?ifMatch,
      'X-Idempotency-Key': key,
      if (force) 'X-Force-Update': 'true',
      'X-Device-Id': ?(deviceId ?? device),
    },
    body: jsonEncode(body),
  );

  /// `DELETE /<kind>/<id>[?_baseUpdatedAt=…]` with the key [key], and
  /// `X-Force-Delete: true` when [force].
  Future<Exchange> delete(
    String id, {
    String? base,
    required String key,
    bool force = false,
    String? deviceId,
  }) => send(
    'DELETE',
    entity(id, base == null ? null : {'_baseUpdatedAt': base}),
    headers: {
      ...headers(),
      'X-Idempotency-Key': key,
      if (force) 'X-Force-Delete': 'true',
      'X-Device-Id': ?(deviceId ?? device),
    },
  );

  /// `POST /batch {"ops": [...]}` — no key: every operation carries its
  /// `opId`.
  Future<Exchange> batch(List<Map<String, Object?>> ops) => send(
    'POST',
    path('batch'),
    headers: {...headers(), 'X-Device-Id': ?device},
    body: jsonEncode({'ops': ops}),
  );

  static String _decoded(http.Response response) {
    try {
      return utf8.decode(response.bodyBytes);
    } on FormatException {
      return response.body;
    }
  }
}

/// The record a body is, by the client's rule: an object with an id or an
/// `updated_at` / `updatedAt` field. `{"ok": true}` and `{"data": {…}}` are
/// not records.
Map<String, Object?>? recordOf(Object? value) {
  if (value is! Map<String, Object?>) return null;
  final looksLikeEntity =
      SyncFields.idFields.any(value.containsKey) ||
      SyncFields.updatedAtFields.any(value.containsKey);
  return looksLikeEntity ? value : null;
}

/// The server's record in a conflict answer, in the client's order:
/// `current`, `serverData`, then the body itself when it is a record.
Map<String, Object?>? conflictRecordOf(Map<String, Object?>? body) {
  if (body == null) return null;
  for (final key in const ['current', 'serverData']) {
    final nested = body[key];
    if (nested is Map<String, Object?> && nested.isNotEmpty) return nested;
  }
  return recordOf(body);
}

/// A record's id as the client reads it.
String? idOf(Map<String, Object?> record) {
  for (final key in SyncFields.idFields) {
    final value = record[key];
    if (value != null) return '$value';
  }
  return null;
}

/// A record's `updated_at` (or `updatedAt`), as the server wrote it.
Object? rawUpdatedAtOf(Map<String, Object?> record) =>
    record[SyncFields.updatedAtSnake] ?? record[SyncFields.updatedAt];

/// A record's `deleted_at` (or `deletedAt`), as the server wrote it.
Object? rawDeletedAtOf(Map<String, Object?> record) =>
    record[SyncFields.deletedAtSnake] ?? record[SyncFields.deletedAt];

/// [raw] read as the client reads a server timestamp, or null when it
/// cannot.
DateTime? parsedTimestamp(Object? raw) {
  if (raw == null) return null;
  try {
    return parseServerTimestamp(raw);
  } on FormatException {
    return null;
  }
}

/// [at] as the client writes a version back: Dart's UTC ISO-8601 form,
/// milliseconds always, microseconds when they are not zero.
String clientForm(DateTime at) => at.toUtc().toIso8601String();
