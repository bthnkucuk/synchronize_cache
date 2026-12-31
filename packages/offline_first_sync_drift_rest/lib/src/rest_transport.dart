import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/src/internal/auth_token_renewer.dart';
import 'package:offline_first_sync_drift_rest/src/internal/http_request_runner.dart';
import 'package:offline_first_sync_drift_rest/src/internal/rest_protocol_codec.dart';

/// Provider function for authorization token (synchronous or asynchronous).
typedef AuthTokenProvider = FutureOr<String> Function();

/// REST implementation of [TransportAdapter] with full conflict resolution support.
///
/// Features:
/// - Automatic retry with exponential backoff
/// - Parallel push support via [pushConcurrency]
/// - Batch API support via [enableBatch]
/// - Conflict detection with `409 Conflict` response handling (and `412` /
///   `428`, for a server that checks preconditions)
/// - Force push headers (`X-Force-Update`, `X-Force-Delete`)
/// - Idempotency support via `X-Idempotency-Key` header
///
/// Example:
/// ```dart
/// final transport = RestTransport(
///   base: Uri.parse('https://api.example.com'),
///   token: () async => 'Bearer ${await getToken()}',
///   pushConcurrency: 5,
/// );
/// ```
class RestTransport implements TransportAdapter {
  /// Creates a new REST transport.
  ///
  /// [base] is the base URL for all API requests.
  /// [token] is a function that returns the authorization token.
  /// [client] is an optional HTTP client (defaults to a new client, which
  /// [close] closes).
  /// [backoffMin] is the minimum retry delay (default: 1 second).
  /// [backoffMax] is the maximum retry delay (default: 2 minutes).
  /// [maxRetries] is the maximum number of retry attempts (default: 5).
  /// [pushConcurrency] is the number of parallel push requests (default: 1).
  /// [enableBatch] enables batch API mode (default: false).
  /// [batchSize] is the maximum operations per batch request (default: 100,
  /// at least 1).
  /// [maxBatchBytes] caps the UTF-8 byte size of each batch request body
  /// (default: `null`, unbounded; at least 1 when set).
  /// [batchPath] is the batch endpoint path (default: 'batch').
  /// [compressRequests] enables gzip request-body compression on `dart:io`
  /// platforms (default: false).
  /// [compressionThresholdBytes] is the minimum raw UTF-8 body size in bytes
  /// before attempting gzip compression (default: 1024).
  /// [refreshToken] renews the credentials after a `401`; see its field.
  /// [sendIfMatch] sends the base version as `If-Match`; see its field.
  /// [sendIfNoneMatch] sends a creation with `If-None-Match: *`; see its
  /// field.
  /// [maxResponseBytes] bounds the answers it reads; see its field.
  RestTransport({
    required this.base,
    required this.token,
    this.refreshToken,
    this.sendIfMatch = false,
    this.sendIfNoneMatch = true,
    http.Client? client,
    this.backoffMin = const Duration(seconds: 1),
    this.backoffMax = const Duration(minutes: 2),
    this.maxRetries = 5,
    this.pushConcurrency = 1,
    this.enableBatch = false,
    this.batchSize = 100,
    this.maxBatchBytes,
    this.batchPath = 'batch',
    this.requestTimeout = const Duration(seconds: 30),
    this.maxResponseBytes = 32 * 1024 * 1024,
    this.compressRequests = false,
    this.compressionThresholdBytes = 1024,
  }) : client = client ?? http.Client(),
       _basePathSegments = [
         for (final segment in base.pathSegments)
           if (segment.isNotEmpty) segment,
       ],
       _baseQueryParameters = base.queryParameters {
    // Chunks of no operations never get to the end of the queue: the push
    // looped forever, collecting empty chunks.
    if (batchSize < 1) {
      throw ArgumentError.value(batchSize, 'batchSize', 'must be at least 1');
    }
    if (maxBatchBytes != null && maxBatchBytes! < 1) {
      throw ArgumentError.value(
        maxBatchBytes,
        'maxBatchBytes',
        'must be at least 1',
      );
    }
    if (compressionThresholdBytes < 0) {
      throw ArgumentError.value(
        compressionThresholdBytes,
        'compressionThresholdBytes',
        'must be >= 0',
      );
    }
    _runner = HttpRequestRunner(
      client: this.client,
      ownsClient: client == null,
      authRenewer: AuthTokenRenewer(refreshToken ?? token),
      backoffMin: backoffMin,
      backoffMax: backoffMax,
      maxRetries: maxRetries,
      requestTimeout: requestTimeout,
      maxResponseBytes: maxResponseBytes,
      compressRequests: compressRequests,
      compressionThresholdBytes: compressionThresholdBytes,
    );
  }

  /// Base URL for all API requests.
  final Uri base;

  /// Authorization token provider function.
  final AuthTokenProvider token;

  /// Asked for new credentials when a request was answered `401`: the
  /// request is then sent once more with what it returns. Without it [token]
  /// is asked again — which helps when it hands out a renewed token by
  /// itself — and a request that would carry the same credentials again is
  /// not sent twice.
  ///
  /// Per request, once: a second `401` fails it as before (a
  /// [TransportException] with status 401, which the engine does not count
  /// against the operation). Requests rejected together — the ops of a
  /// batch, [pushConcurrency] of them at once — share one renewal, and the
  /// ones still to be sent carry the renewed credentials from the start.
  /// Should it throw, the request fails with the `401` it got.
  final AuthTokenProvider? refreshToken;

  /// Whether a write carries its base version as `If-Match` — for a server
  /// that checks versions with HTTP preconditions and answers a stale write
  /// `412 Precondition Failed` (or `428 Precondition Required` when it
  /// is missing). The value is the base version as the body's
  /// `_baseUpdatedAt` has it, as a strong entity tag:
  /// `"2026-01-02T03:04:05.006Z"`.
  ///
  /// Only an upsert or a delete that has a base; never a force push, and not
  /// the ops of a batch request, which carry `baseUpdatedAt` in the body.
  /// Off by default: a server whose own entity tags look different would
  /// turn every write down. `412` and `428` are conflicts whether it is on
  /// or not.
  final bool sendIfMatch;

  /// Whether a creation — an upsert without a base version, a `PUT` to the
  /// record's URL — carries `If-None-Match: *`: the server is to store it
  /// only when it holds no live record under that id, and to answer `409`
  /// with the record it holds otherwise, which the engine resolves by the
  /// table's strategy. Without it one id created on two devices — an id
  /// made from a date or a natural key — was a silent overwrite of the
  /// first.
  ///
  /// On by default. A server that ignores the header writes as before: the
  /// last creation wins. Turn it off for a server that cannot take it — in a
  /// browser, a server whose CORS `Access-Control-Allow-Headers` does not
  /// list it fails every creation's preflight. Never a force push, a delete,
  /// a `POST` (an upsert without an id) or the ops of a batch request.
  final bool sendIfNoneMatch;

  /// HTTP client used for requests.
  final http.Client client;

  /// Minimum delay between retry attempts.
  final Duration backoffMin;

  /// Maximum delay between retry attempts.
  final Duration backoffMax;

  /// Maximum number of retry attempts.
  final int maxRetries;

  /// Number of concurrent push requests.
  ///
  /// If 1, requests are sent sequentially (default).
  /// If > 1, requests are sent in parallel via a sliding worker pool.
  final int pushConcurrency;

  /// Enable batch API mode.
  final bool enableBatch;

  /// Maximum operations per batch request.
  final int batchSize;

  /// Optional UTF-8 byte budget per batch request body when [enableBatch] is
  /// true.
  ///
  /// When set, each batch chunk stops before adding another operation that
  /// would push its JSON body past [maxBatchBytes] (or past [batchSize]
  /// operations, whichever comes first). A single operation whose own encoded
  /// envelope exceeds [maxBatchBytes] is still sent in its own 1-operation
  /// chunk so the queue never stalls.
  final int? maxBatchBytes;

  /// Batch endpoint path (relative to [base]).
  final String batchPath;

  /// Whether to gzip-compress HTTP request bodies (`Content-Encoding: gzip`)
  /// when running on `dart:io` platforms.
  ///
  /// Only bodies whose UTF-8 byte length is at least
  /// [compressionThresholdBytes] and whose gzip output is strictly smaller
  /// than the raw bytes are sent compressed. On JS/Web platforms without
  /// `dart:io`, requests are sent uncompressed.
  final bool compressRequests;

  /// Minimum raw UTF-8 request body size in bytes before [compressRequests]
  /// attempts gzip compression. Defaults to 1024 bytes.
  final int compressionThresholdBytes;

  /// How long one HTTP attempt may go without sending or receiving
  /// anything: getting a connection, then between the parts of the request
  /// body the connection takes, until the head of the answer, and between
  /// the parts of its body.
  ///
  /// Without a bound a half-open connection (captive portal, carrier NAT
  /// drop, app suspended mid-request) never completes and never fails, so no
  /// retry is triggered and `SyncEngine.sync()` never returns. A timed-out
  /// attempt counts as a network failure and is retried like one.
  ///
  /// It used to bound the whole attempt: on a slow link that kept
  /// delivering, a page or a write that took longer never got through — at
  /// 30 seconds and 32 kB/s, no page over a megabyte. A link that keeps
  /// moving bytes is not cut now. What the request body hands to the
  /// connection counts as sent; a client that reads the whole body before it
  /// sends any of it (a browser's) counts the upload as one silence.
  ///
  /// A timeout once the connection was there does not stop the rest of a
  /// push: the op stays queued, not counted against it, and goes again
  /// under its `X-Idempotency-Key`. A timeout while getting the connection
  /// does, like a refused one — the network may be gone.
  ///
  /// The timed-out request is aborted, which closes its connection, when
  /// [client] supports it ([http.Abortable]) — `package:http`'s own clients
  /// do. Pass `null` to disable.
  final Duration? requestTimeout;

  /// The largest answer this transport reads, in bytes: 32 MiB by default,
  /// `null` for any size.
  ///
  /// An answer is read whole into memory before it is decoded. One that is
  /// larger — a `Content-Length` that says so, or a body that goes on past
  /// it — is not read on: the request is aborted and fails with a
  /// [TransportException] that names this limit, and it is not sent again,
  /// since the server would answer it the same way. Discarded error/redirect
  /// bodies on attempts that will be retried or followed are skipped without
  /// tripping this limit. Without a bound a server that streamed a body
  /// without end — broken, hostile, or something between the app and it — was
  /// read until the app ran out of memory.
  ///
  /// A page is as large as its rows: raise this for rows that carry a lot
  /// (images as base64, long documents), or ask for fewer rows at a time
  /// (`SyncConfig.pageSize`).
  final int? maxResponseBytes;

  final List<String> _basePathSegments;
  final Map<String, String> _baseQueryParameters;
  late final HttpRequestRunner _runner;

  static final _jsonUtf8 = JsonUtf8Encoder();
  static final _batchPrefixBytes = utf8.encode('{"ops":[');
  static final _batchSuffixBytes = utf8.encode(']}');
  static const _commaByte = 0x2c;

  /// Closes the HTTP client this transport created and cancels pending
  /// retry backoffs and in-flight attempts.
  ///
  /// A [client] passed to the constructor belongs to the caller and stays
  /// open. The connections of a client are only released when it is closed;
  /// `SyncEngine.dispose()` does not call this.
  void close() => _runner.close();

  /// URL below [base] for a developer-supplied [path]: a kind or a configured
  /// endpoint such as [batchPath], which may contain `/`.
  Uri _url(String path, [Map<String, String>? query]) =>
      _resolve(path.split('/'), query);

  /// URL of a single entity.
  ///
  /// [id] is user data, so it is always encoded as exactly one path segment.
  /// Throws a [TransportException] for ids no encoding can make safe (`""`,
  /// `"."`, `".."`).
  Uri _entityUrl(String kind, String id, [Map<String, String>? query]) {
    if (id.isEmpty || id == '.' || id == '..') {
      throw TransportException(
        'Entity id ${jsonEncode(id)} of kind "$kind" cannot be addressed as a '
        'URL path segment',
      );
    }
    return _resolve([...kind.split('/'), id], query);
  }

  Uri _resolve(List<String> segments, Map<String, String>? query) {
    final Map<String, String>? parameters;
    if (_baseQueryParameters.isEmpty) {
      parameters = (query == null || query.isEmpty) ? null : query;
    } else if (query == null || query.isEmpty) {
      parameters = _baseQueryParameters;
    } else {
      parameters = {..._baseQueryParameters, ...query};
    }
    return base.replace(
      pathSegments: [
        ..._basePathSegments,
        for (final segment in segments)
          if (segment.isNotEmpty) segment,
      ],
      queryParameters: parameters,
    );
  }

  Map<String, String> _headers(String auth, {String? version}) {
    final headers = {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'Authorization': auth,
    };
    if (version != null) {
      headers['If-Match'] = version;
    }
    return headers;
  }

  /// `X-Idempotency-Key` of [op]'s request, the same for every attempt of
  /// that request: a server that applied it can tell a retry.
  String _idempotencyKey(
    Op op, {
    required bool force,
    List<int> bodyBytes = const [],
  }) => force ? '${op.opId}:force:${fnv1a32Hex(bodyBytes)}' : op.opId;

  String? _ifMatch(DateTime? base, {required bool force}) =>
      !sendIfMatch || force || base == null
      ? null
      : '"${base.toUtc().toIso8601String()}"';

  static Uint8List _jsonBytes(Object? value) {
    final bytes = _jsonUtf8.convert(value);
    return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
  }

  PushError _encodeError(Op op, Object error, StackTrace stackTrace) =>
      PushError(
        TransportException(
          'Payload of ${op.kind}/${op.id} cannot be encoded as JSON: $error',
          cause: error,
          stackTrace: stackTrace,
        ),
        stackTrace,
      );

  /// Pulls entities from the server with pagination.
  ///
  /// Makes a GET request to `/{kind}` with query parameters:
  /// - `updatedSince`: ISO8601 timestamp
  /// - `limit`: page size
  /// - `pageToken`: next page token (if provided)
  /// - `afterId`: cursor ID (if provided)
  /// - `includeDeleted`: include soft-deleted entities
  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    final rawAuth = token();
    final auth = rawAuth is String ? rawAuth : await rawAuth;
    final params = <String, String>{
      'updatedSince': updatedSince.toUtc().toIso8601String(),
      'limit': '$pageSize',
      'includeDeleted': includeDeleted ? 'true' : 'false',
    };
    if (pageToken != null) params['pageToken'] = pageToken;
    if (afterId != null) params['afterId'] = afterId;

    final res = await _runner.withRetry(
      'GET',
      _url(kind, params),
      headers: _headers(auth),
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final Object? body;
      try {
        body = decodeJsonBody(res);
      } on FormatException catch (e, st) {
        throw TransportException.parseError(decodeResponseSnippet(res), e, st);
      }
      if (body is! Map<String, Object?>) {
        throw TransportException.parseError(
          decodeResponseSnippet(res),
          const FormatException('A page is a JSON object with "items"'),
        );
      }
      final items = switch (body['items']) {
        null => const <Map<String, Object?>>[],
        final List<Object?> items => items.cast<Map<String, Object?>>(),
        _ => throw TransportException.parseError(
          decodeResponseSnippet(res),
          const FormatException('The page\'s "items" is not a list'),
        ),
      };
      if (subMicrosecondVersion(body['items'])
          case (final id, final version)?) {
        throw TransportException.parseError(
          decodeResponseSnippet(res),
          FormatException(
            'The version of "$kind" ${jsonEncode(id)} is $version: finer than '
            'a microsecond. A client keeps microseconds (a browser '
            'milliseconds) and can never send it back as it is: every edit '
            'of the row would be a conflict with its own base, and every pull '
            'would read it again. Store and compare versions at microseconds '
            'at most (Go: Truncate(time.Microsecond)).',
          ),
        );
      }
      final next = switch (body['nextPageToken']) {
        null => null,
        final String token => token,
        final num token => '$token',
        _ => throw TransportException.parseError(
          decodeResponseSnippet(res),
          const FormatException('The page\'s "nextPageToken" is not a string'),
        ),
      };
      return PullPage(items: items, nextPageToken: next);
    }
    throw buildHttpError(res);
  }

  /// Pushes operations to the server.
  ///
  /// If [enableBatch] is true, uses batch API.
  /// If [pushConcurrency] > 1, sends requests in parallel via a sliding worker
  /// pool so fast slots never stall behind slow stragglers.
  ///
  /// Returns [BatchPushResult] with results for each operation.
  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    if (ops.isEmpty) {
      return const BatchPushResult(results: []);
    }

    final rawAuth = token();
    final auth = rawAuth is String ? rawAuth : await rawAuth;

    if (enableBatch) {
      return _pushBatch(ops, auth);
    }

    if (pushConcurrency > 1 && ops.length > 1) {
      final results = List<OpPushResult?>.filled(ops.length, null);
      PushError? blocked;
      var nextIndex = 0;

      Future<void> worker() async {
        while (true) {
          final index = nextIndex;
          if (index >= ops.length) return;
          nextIndex = index + 1;
          final op = ops[index];
          final currentBlocked = blocked;
          if (currentBlocked != null) {
            results[index] = _notAttempted(op, currentBlocked);
            continue;
          }
          final result = await _pushSingleOp(op, auth);
          results[index] = OpPushResult(opId: op.opId, result: result);
          blocked ??= _blockingErrorOf(result);
        }
      }

      final workerCount = math.min(pushConcurrency, ops.length);
      await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);
      return BatchPushResult(results: [for (final r in results) r!]);
    }

    // Sequential push
    final results = <OpPushResult>[];
    PushError? blocked;
    for (final op in ops) {
      if (blocked != null) {
        results.add(_notAttempted(op, blocked));
        continue;
      }
      final result = await _pushSingleOp(op, auth);
      results.add(OpPushResult(opId: op.opId, result: result));
      blocked = _blockingErrorOf(result);
    }

    return BatchPushResult(results: results);
  }

  /// Returns [result] when it indicates remaining ops would fail the same way
  /// (lost network after all retries, or rejected `401` token).
  PushError? _blockingErrorOf(PushResult result) {
    if (result is! PushError) return null;
    final error = result.error;
    if (error case NetworkException(
      cause: StalledException(established: true),
    )) {
      return null;
    }
    if (error is NetworkException ||
        (error is TransportException && error.statusCode == 401)) {
      return result;
    }
    return null;
  }

  OpPushResult _notAttempted(Op op, PushError blocked) =>
      OpPushResult(opId: op.opId, result: blocked);

  Future<BatchPushResult> _pushBatch(List<Op> ops, String auth) async {
    final resultsById = <String, OpPushResult>{};
    var anyChunkSucceeded = false;
    (SyncException, StackTrace)? firstFailure;

    Future<void> runChunk(({List<Op> ops, Uint8List body}) chunk) async {
      try {
        final batchRes = await _pushBatchChunk(chunk.ops, chunk.body, auth);
        anyChunkSucceeded = true;
        for (final r in batchRes.results) {
          resultsById[r.opId] = r;
        }
      } on Object catch (e, st) {
        final normalized = e is SyncException
            ? e
            : NetworkException.fromError(e, st);
        firstFailure ??= (normalized, st);
        final pushErr = PushError(normalized, st);
        for (final op in chunk.ops) {
          resultsById[op.opId] = OpPushResult(opId: op.opId, result: pushErr);
        }
      }
    }

    final chunkIterator = _batchChunks(
      ops,
      onEncodeError: resultsById,
    ).iterator;
    if (pushConcurrency > 1) {
      Future<void> worker() async {
        while (firstFailure == null && chunkIterator.moveNext()) {
          final chunk = chunkIterator.current;
          await runChunk(chunk);
        }
      }

      await Future.wait([for (var w = 0; w < pushConcurrency; w++) worker()]);
    } else {
      while (firstFailure == null && chunkIterator.moveNext()) {
        await runChunk(chunkIterator.current);
      }
    }

    if (firstFailure case (final error, final st)) {
      if (!anyChunkSucceeded) {
        Error.throwWithStackTrace(error, st);
      }
      final pushErr = PushError(error, st);
      for (final op in ops) {
        resultsById.putIfAbsent(
          op.opId,
          () => OpPushResult(opId: op.opId, result: pushErr),
        );
      }
    }

    return BatchPushResult(
      results: [for (final op in ops) resultsById[op.opId]!],
    );
  }

  /// Lazily encodes [ops] directly to UTF-8 JSON batch chunks bounded by
  /// [batchSize] and optional [maxBatchBytes]. An op whose payload cannot be
  /// encoded is recorded in [onEncodeError] without aborting valid chunks.
  Iterable<({List<Op> ops, Uint8List body})> _batchChunks(
    List<Op> ops, {
    required Map<String, OpPushResult> onEncodeError,
  }) sync* {
    final byteLimit = maxBatchBytes;
    var currentOps = <Op>[];
    var builder = BytesBuilder(copy: false)..add(_batchPrefixBytes);

    ({List<Op> ops, Uint8List body}) takeChunk() {
      builder.add(_batchSuffixBytes);
      final chunk = (ops: currentOps, body: builder.takeBytes());
      currentOps = <Op>[];
      builder = BytesBuilder(copy: false)..add(_batchPrefixBytes);
      return chunk;
    }

    for (final op in ops) {
      final Uint8List encoded;
      try {
        encoded = _encodeBatchOpBytes(op);
      } on Object catch (e, st) {
        onEncodeError[op.opId] = OpPushResult(
          opId: op.opId,
          result: _encodeError(op, e, st),
        );
        continue;
      }

      if (currentOps.isNotEmpty &&
          (currentOps.length >= batchSize ||
              (byteLimit != null &&
                  builder.length +
                          1 +
                          encoded.length +
                          _batchSuffixBytes.length >
                      byteLimit))) {
        yield takeChunk();
      }

      if (currentOps.isNotEmpty) builder.addByte(_commaByte);
      builder.add(encoded);
      currentOps.add(op);
    }

    if (currentOps.isNotEmpty) yield takeChunk();
  }

  Uint8List _encodeBatchOpBytes(Op op) => _jsonBytes({
    'opId': op.opId,
    'kind': op.kind,
    'id': op.id,
    'type': op is UpsertOp ? 'upsert' : 'delete',
    if (op is UpsertOp) 'payload': op.payloadJson,
    if (op.baseUpdatedAt case final base?)
      'baseUpdatedAt': base.toUtc().toIso8601String(),
  });

  Future<BatchPushResult> _pushBatchChunk(
    List<Op> chunk,
    Uint8List bodyBytes,
    String auth,
  ) async {
    final uri = _url(batchPath);
    final res = await _runner.withRetry(
      'POST',
      uri,
      headers: _headers(auth),
      bodyBytes: bodyBytes,
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final Object? decoded;
      try {
        decoded = decodeJsonBody(res);
      } on FormatException catch (e, st) {
        // A 2xx write answer that is not JSON at all (captive portal, proxy
        // HTML, truncated body) is environmental — matching single-op writes.
        throw NetworkException(
          'The answer to POST ${uri.path} is not valid JSON',
          TransportException.parseError(decodeResponseSnippet(res), e, st),
          st,
        );
      }
      if (decoded is! Map<String, Object?>) {
        throw TransportException.parseError(
          decodeResponseSnippet(res),
          const FormatException('A batch response must be a JSON object'),
        );
      }
      final rawResults = decoded['results'];
      final List<Object?> resultsJson;
      if (rawResults == null) {
        resultsJson = const [];
      } else if (rawResults is List<Object?>) {
        resultsJson = rawResults;
      } else {
        throw TransportException.parseError(
          decodeResponseSnippet(res),
          const FormatException('The batch response "results" is not a list'),
        );
      }

      final resultsMap = <String, OpPushResult>{};
      for (final rawItem in resultsJson) {
        if (rawItem is! Map<String, Object?>) {
          throw TransportException.parseError(
            decodeResponseSnippet(res),
            const FormatException(
              'Each batch result item must be a JSON object',
            ),
          );
        }
        final opId = rawItem['opId'];
        if (opId is! String || opId.isEmpty) {
          throw TransportException.parseError(
            decodeResponseSnippet(res),
            const FormatException(
              'Each batch result item must have a non-empty string "opId"',
            ),
          );
        }
        final opRes = parseBatchItem(opId, rawItem);
        resultsMap[opRes.opId] = opRes;
      }

      final results = [
        for (final op in chunk)
          resultsMap[op.opId] ??
              OpPushResult(
                opId: op.opId,
                result: PushError(
                  TransportException(
                    'No result for op ${op.opId} in batch response',
                  ),
                ),
              ),
      ];
      return BatchPushResult(results: results);
    }

    if (res.statusCode >= 300 && res.statusCode < 400) {
      throw buildNotFollowedRedirect(
        res.statusCode,
        request: 'POST ${uri.path}',
        location: res.headers['location'],
        body: decodeResponseSnippet(res),
      );
    }

    throw buildHttpError(res);
  }

  Future<PushResult> _pushSingleOp(
    Op op,
    String auth, {
    bool force = false,
  }) async {
    try {
      if (op is UpsertOp) {
        return await _pushUpsert(op, auth, force: force);
      } else if (op is DeleteOp) {
        return await _pushDelete(op, auth, force: force);
      }
      return PushError(ArgumentError('Unknown operation type: $op'));
    } on SyncException catch (e, st) {
      return PushError(e, st);
    } catch (e, st) {
      return PushError(NetworkException.fromError(e, st), st);
    }
  }

  Future<PushResult> _pushUpsert(
    UpsertOp op,
    String auth, {
    bool force = false,
  }) async {
    final id = op.id;
    final method = id.isEmpty ? 'POST' : 'PUT';
    final uri = id.isEmpty ? _url(op.kind) : _entityUrl(op.kind, id);

    // Avoid cloning op.payloadJson when no `_baseUpdatedAt` field is added.
    final payload = (op.baseUpdatedAt != null && !force)
        ? <String, Object?>{
            ...op.payloadJson,
            '_baseUpdatedAt': op.baseUpdatedAt!.toUtc().toIso8601String(),
          }
        : op.payloadJson;

    final Uint8List bodyBytes;
    try {
      bodyBytes = _jsonBytes(payload);
    } on Object catch (e, st) {
      return _encodeError(op, e, st);
    }

    final headers = _headers(
      auth,
      version: _ifMatch(op.baseUpdatedAt, force: force),
    );
    headers['X-Idempotency-Key'] = _idempotencyKey(
      op,
      force: force,
      bodyBytes: bodyBytes,
    );
    if (force) {
      headers['X-Force-Update'] = 'true';
    } else if (sendIfNoneMatch && op.baseUpdatedAt == null && id.isNotEmpty) {
      headers['If-None-Match'] = '*';
    }

    final res = await _runner.withRetry(
      method,
      uri,
      headers: headers,
      bodyBytes: bodyBytes,
    );

    final request = '$method ${uri.path}';
    return classifyWriteStatus(
      res.statusCode,
      success: () => switch (decodeSuccessWriteBody(res, request)) {
        (body: _, error: final error?) => PushError(error),
        (:final body, error: _) => PushSuccess(
          serverData: extractEntityRecord(body),
          serverVersion: res.headers['etag'],
        ),
      },
      conflict: () => parseConflictResponse(res),
      errorBody: () => decodeResponseSnippet(res),
      retryAfter: HttpRequestRunner.waitAskedBy(res),
      request: request,
      location: res.headers['location'],
    );
  }

  Future<PushResult> _pushDelete(
    DeleteOp op,
    String auth, {
    bool force = false,
  }) async {
    final headers = _headers(
      auth,
      version: _ifMatch(op.baseUpdatedAt, force: force),
    );
    headers['X-Idempotency-Key'] = _idempotencyKey(op, force: force);
    if (force) {
      headers['X-Force-Delete'] = 'true';
    }

    Map<String, String>? queryParams;
    if (op.baseUpdatedAt != null && !force) {
      queryParams = {
        '_baseUpdatedAt': op.baseUpdatedAt!.toUtc().toIso8601String(),
      };
    }

    final deleteUri = _entityUrl(op.kind, op.id, queryParams);
    final res = await _runner.withRetry('DELETE', deleteUri, headers: headers);

    final request = 'DELETE ${deleteUri.path}';
    return classifyWriteStatus(
      res.statusCode,
      success: () => switch (decodeSuccessWriteBody(res, request)) {
        (body: _, error: final error?) => PushError(error),
        _ => const PushSuccess(),
      },
      conflict: () => parseConflictResponse(res),
      errorBody: () => decodeResponseSnippet(res),
      retryAfter: HttpRequestRunner.waitAskedBy(res),
      request: request,
      location: res.headers['location'],
    );
  }

  /// Forces push of an operation, bypassing conflict detection.
  ///
  /// Sends `X-Force-Update` or `X-Force-Delete` header.
  @override
  Future<PushResult> forcePush(Op op) async {
    final rawAuth = token();
    final auth = rawAuth is String ? rawAuth : await rawAuth;
    return _pushSingleOp(op, auth, force: true);
  }

  /// Fetches a single entity from the server.
  ///
  /// Makes a GET request to `/{kind}/{id}`.
  /// Returns [FetchSuccess], [FetchNotFound], or [FetchError].
  @override
  Future<FetchResult> fetch({required String kind, required String id}) async {
    try {
      final rawAuth = token();
      final auth = rawAuth is String ? rawAuth : await rawAuth;
      final uri = _entityUrl(kind, id);

      final res = await _runner.withRetry('GET', uri, headers: _headers(auth));

      if (res.statusCode == 200) {
        final Object? decoded;
        try {
          decoded = decodeJsonBody(res);
        } on FormatException catch (e, st) {
          return FetchError(
            TransportException.parseError(decodeResponseSnippet(res), e, st),
            st,
          );
        }
        if (decoded is! Map<String, Object?>) {
          return FetchError(
            TransportException.parseError(
              decodeResponseSnippet(res),
              const FormatException('An entity response must be a JSON object'),
            ),
          );
        }
        return FetchSuccess(data: decoded, version: res.headers['etag']);
      }

      if (res.statusCode == 404) {
        return const FetchNotFound();
      }

      return FetchError(buildHttpError(res));
    } on FormatException catch (e, st) {
      return FetchError(TransportException.parseError('', e, st), st);
    } on SyncException catch (e, st) {
      return FetchError(e, st);
    } catch (e, st) {
      return FetchError(NetworkException.fromError(e, st), st);
    }
  }

  /// Checks server health.
  ///
  /// Makes a GET request to `/health`.
  /// Returns `true` if server responds with 2xx status.
  @override
  Future<bool> health() async {
    if (_runner.isClosed) return false;
    try {
      final rawAuth = token();
      final auth = rawAuth is String ? rawAuth : await rawAuth;
      final res = await _runner.attempt('GET', _url('health'), _headers(auth));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
