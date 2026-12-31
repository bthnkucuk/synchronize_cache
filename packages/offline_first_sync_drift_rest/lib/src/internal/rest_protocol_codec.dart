import 'dart:convert';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/src/internal/http_request_runner.dart';

/// Maximum bytes retained in [TransportException.responseBody] diagnostic
/// snippets; smaller bodies are kept verbatim.
const maxErrorResponseBodyBytes = 8 * 1024;

final _utf8JsonDecoder = utf8.decoder.fuse(json.decoder);

final _charsetPattern = RegExp(
  r';\s*charset\s*=\s*(?:"([^"]*)"|([^;\s]*))',
  caseSensitive: false,
);

final _fractionPattern = RegExp(r':\d\d[.,](\d+)');
final _nonZeroDigit = RegExp('[1-9]');

/// Returns an explicit non-UTF-8 [Encoding] declared in a `Content-Type`
/// header (such as `charset=iso-8859-1`), or `null` when UTF-8 should be used.
Encoding? _explicitNonUtf8Encoding(String? contentType) {
  if (contentType == null) return null;
  final match = _charsetPattern.firstMatch(contentType);
  if (match == null) return null;
  final raw = (match[1] ?? match[2])?.trim().toLowerCase();
  if (raw == null || raw.isEmpty || raw == 'utf-8' || raw == 'utf8') {
    return null;
  }
  final encoding = Encoding.getByName(raw);
  if (encoding == null || encoding == utf8) return null;
  return encoding;
}

/// Decodes JSON directly from [res]`'s raw bytes using a fused decoder,
/// defaulting to UTF-8 (stripping any UTF-8 BOM) regardless of `Content-Type`
/// while honoring explicit non-UTF-8 charsets such as `charset=iso-8859-1`.
Object? decodeJsonBody(http.Response res) {
  final bytes = res.bodyBytes;
  final encoding = _explicitNonUtf8Encoding(res.headers['content-type']);
  if (encoding != null) {
    return encoding.decoder.fuse(json.decoder).convert(bytes);
  }
  final view =
      bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF
      ? Uint8List.sublistView(bytes, 3)
      : bytes;
  return _utf8JsonDecoder.convert(view);
}

/// Decodes [res] as a JSON object (`Map<String, Object?>`).
///
/// Throws [TransportException.parseError] when the body is malformed JSON or
/// not an object. When [nonJsonRequest] is provided, malformed JSON (e.g. a
/// captive-portal HTML page on a `2xx` write) is wrapped in a
/// [NetworkException] instead.
Map<String, Object?> decodeJsonObject(
  http.Response res,
  String expectedObjectMessage, {
  String? nonJsonRequest,
}) {
  final Object? body;
  try {
    body = decodeJsonBody(res);
  } on FormatException catch (e, st) {
    final parseErr = TransportException.parseError(
      decodeResponseSnippet(res),
      e,
      st,
    );
    if (nonJsonRequest != null) {
      throw NetworkException(
        'The answer to $nonJsonRequest is not valid JSON',
        parseErr,
        st,
      );
    }
    Error.throwWithStackTrace(parseErr, st);
  }
  if (body is! Map<String, Object?>) {
    throw TransportException.parseError(
      decodeResponseSnippet(res),
      FormatException(expectedObjectMessage),
    );
  }
  return body;
}

/// Decodes a nullable list field [field] from JSON object [body], throwing
/// [TransportException.parseError] when present and not a JSON list.
List<Object?> decodeJsonListField(
  http.Response res,
  Map<String, Object?> body,
  String field,
  String errorMessage,
) => switch (body[field]) {
  null => const [],
  final List<Object?> list => list,
  _ => throw TransportException.parseError(
    decodeResponseSnippet(res),
    FormatException(errorMessage),
  ),
};

/// Decodes a bounded diagnostic text snippet from [res] without pinning huge
/// error bodies in memory; responses up to [maxErrorResponseBodyBytes] are
/// returned verbatim.
String decodeResponseSnippet(http.Response res) {
  final bytes = res.bodyBytes;
  if (bytes.isEmpty) return '';
  final truncated = bytes.length > maxErrorResponseBodyBytes;
  final slice = truncated
      ? Uint8List.sublistView(bytes, 0, maxErrorResponseBodyBytes)
      : bytes;
  final encoding = _explicitNonUtf8Encoding(res.headers['content-type']);
  String text;
  if (encoding != null) {
    try {
      text = encoding.decode(slice);
    } on FormatException {
      text = utf8.decode(slice, allowMalformed: true);
    }
  } else {
    text = utf8.decode(slice, allowMalformed: true);
  }
  if (!truncated) return text;
  return '$text... [truncated, ${bytes.length} bytes total]';
}

/// The first of [rows] whose version — `updated_at` / `updatedAt`, as a
/// string — is finer than a microsecond, as `(id, version)`; null otherwise.
(Object?, String)? subMicrosecondVersion(Object? rows) {
  if (rows is! List<Object?>) return null;
  for (final row in rows) {
    if (row is! Map<String, Object?>) continue;
    for (final field in SyncFields.updatedAtFields) {
      final version = row[field];
      if (version is! String) continue;
      final digits = _fractionPattern.firstMatch(version)?.group(1);
      if (digits != null &&
          digits.length > 6 &&
          digits.substring(6).contains(_nonZeroDigit)) {
        return (row[SyncFields.id], version);
      }
    }
  }
  return null;
}

/// Returns [value] when it looks like an entity row (an object carrying an id
/// or `updatedAt` field); null otherwise.
Map<String, Object?>? extractEntityRecord(Object? value) {
  if (value is! Map<String, Object?>) return null;
  final looksLikeEntity =
      SyncFields.idFields.any(value.containsKey) ||
      SyncFields.updatedAtFields.any(value.containsKey);
  return looksLikeEntity ? value : null;
}

/// Builds a [TransportException] for an unsuccessful [res], carrying bounded
/// diagnostics and any retryable `Retry-After` wait.
TransportException buildHttpError(http.Response res) => TransportException(
  'HTTP error ${res.statusCode}',
  statusCode: res.statusCode,
  responseBody: decodeResponseSnippet(res),
  retryAfter: HttpRequestRunner.waitAskedBy(res),
);

/// Builds the [NetworkException] for a write answered with a redirect it did
/// not follow.
NetworkException buildNotFollowedRedirect(
  int status, {
  String? request,
  String? location,
  String? body,
}) => NetworkException(
  '${request ?? 'A write'} was answered $status '
  '${location == null ? 'without a Location' : 'to $location'}, which a '
  'write does not follow: it follows a 307 or a 308 to the same origin '
  'only. Has the API moved? Point the transport\'s base at it.',
  TransportException(
    'HTTP error $status',
    statusCode: status,
    responseBody: body,
  ),
);

/// Classifies the HTTP status of a write (single upsert, delete, or batch item).
PushResult classifyWriteStatus(
  int status, {
  required PushResult Function() success,
  required PushResult Function() conflict,
  required String? Function() errorBody,
  Duration? retryAfter,
  String? request,
  String? location,
}) => switch (status) {
  >= 200 && < 300 => success(),
  >= 300 && < 400 => PushError(
    buildNotFollowedRedirect(
      status,
      request: request,
      location: location,
      body: errorBody(),
    ),
  ),
  404 => const PushNotFound(),
  409 || 412 || 428 => conflict(),
  _ => PushError(
    TransportException(
      'HTTP error $status',
      statusCode: status,
      responseBody: errorBody(),
      retryAfter: retryAfter,
    ),
  ),
};

/// Decodes a `2xx` write response body directly from UTF-8 bytes, or reports a
/// non-JSON captive-portal/proxy answer as an environmental [NetworkException].
({Object? body, NetworkException? error}) decodeSuccessWriteBody(
  http.Response res,
  String request,
) {
  if (res.bodyBytes.isEmpty) return (body: null, error: null);
  try {
    return (body: decodeJsonBody(res), error: null);
  } on FormatException {
    // Not JSON: not the API's answer.
  }
  final type = res.headers['content-type'];
  final what = 'that is not JSON${type == null ? '' : ', labelled $type'}';
  return (
    body: null,
    error: NetworkException(
      'The answer to $request is not the API\'s: a ${res.statusCode} with '
      'a body $what (${res.bodyBytes.length} bytes) — a captive portal, a '
      'proxy, a static host\'s page. The write is not taken for done.',
      TransportException(
        'HTTP ${res.statusCode} with a body $what',
        statusCode: res.statusCode,
        responseBody: decodeResponseSnippet(res),
      ),
    ),
  );
}

/// Turns a `409` / `412` / `428` HTTP response into [PushConflict], or into
/// [PushError] when the response carries no usable server record.
PushResult parseConflictResponse(http.Response res) {
  Object? body;
  if (res.bodyBytes.isNotEmpty) {
    try {
      body = decodeJsonBody(res);
    } on FormatException {
      body = null;
    }
  }
  return parseConflictMap(
    body is Map<String, Object?> ? body : const {},
    status: res.statusCode,
    headerEtag: res.headers['etag'],
    rawBodySnippet: () => decodeResponseSnippet(res),
  );
}

/// Turns a decoded conflict object into [PushConflict] (stamping missing
/// timestamps from [clock]), or [PushError] when no server record is present.
PushResult parseConflictMap(
  Map<String, Object?> body, {
  required int status,
  String? headerEtag,
  String Function()? rawBodySnippet,
}) {
  final serverData = _conflictRecord(body);
  if (serverData == null) {
    return PushError(
      TransportException.httpError(
        status,
        rawBodySnippet != null ? rawBodySnippet() : jsonEncode(body),
      ),
    );
  }

  return PushConflict(
    serverData: serverData,
    serverTimestamp:
        _conflictTimestamp(body, serverData) ?? clock.now().toUtc(),
    serverVersion:
        body['version']?.toString() ??
        serverData['version']?.toString() ??
        headerEtag,
  );
}

/// Parses one validated item of a batch response (`opId` already validated).
OpPushResult parseBatchItem(String opId, Map<String, Object?> item) {
  final statusCode = item['statusCode'];
  if (statusCode is! int) {
    return OpPushResult(
      opId: opId,
      result: PushError(
        TransportException.parseError(
          jsonEncode(item),
          FormatException('Batch result of op $opId has no integer statusCode'),
        ),
      ),
    );
  }

  return OpPushResult(
    opId: opId,
    result: classifyWriteStatus(
      statusCode,
      success: () => PushSuccess(
        serverData: extractEntityRecord(item['data']),
        serverVersion: item['version']?.toString(),
      ),
      conflict: () {
        final rawError = item['error'];
        return parseConflictMap(
          rawError is Map<String, Object?> ? rawError : item,
          status: statusCode,
        );
      },
      errorBody: () {
        final error = item['error'];
        return error == null ? null : jsonEncode(error);
      },
    ),
  );
}

Map<String, Object?>? _conflictRecord(Map<String, Object?> body) {
  for (final key in const ['current', 'serverData']) {
    final nested = body[key];
    if (nested is Map<String, Object?> && nested.isNotEmpty) return nested;
  }
  return extractEntityRecord(body);
}

DateTime? _conflictTimestamp(
  Map<String, Object?> body,
  Map<String, Object?> serverData,
) => tryParseServerTimestamp(
  body['serverTimestamp'] ??
      serverData[SyncFields.updatedAt] ??
      serverData[SyncFields.updatedAtSnake],
);
