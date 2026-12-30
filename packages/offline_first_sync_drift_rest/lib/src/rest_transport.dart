import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/src/internal/gzip_codec.dart';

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
       _ownsClient = client == null {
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

  /// Whether [client] was created by this transport, and so is closed by
  /// [close].
  final bool _ownsClient;

  /// Minimum delay between retry attempts.
  final Duration backoffMin;

  /// Maximum delay between retry attempts.
  final Duration backoffMax;

  /// Maximum number of retry attempts.
  final int maxRetries;

  /// Number of concurrent push requests.
  ///
  /// If 1, requests are sent sequentially (default).
  /// If > 1, requests are sent in parallel batches.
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
  /// since the server would answer it the same way. Without a bound a server
  /// that streamed a body without end — broken, hostile, or something
  /// between the app and it — was read until the app ran out of memory.
  ///
  /// A page is as large as its rows: raise this for rows that carry a lot
  /// (images as base64, long documents), or ask for fewer rows at a time
  /// (`SyncConfig.pageSize`).
  final int? maxResponseBytes;

  static const _closedError = NetworkException('RestTransport is closed');

  bool _closed = false;
  final Set<void Function()> _cancelOnClose = {};

  /// Closes the HTTP client this transport created and cancels pending
  /// retry backoffs and in-flight attempts.
  ///
  /// A [client] passed to the constructor belongs to the caller and stays
  /// open. The connections of a client are only released when it is closed;
  /// `SyncEngine.dispose()` does not call this.
  void close() {
    if (_closed) return;
    _closed = true;
    final pending = _cancelOnClose.toList();
    _cancelOnClose.clear();
    for (final cancel in pending) {
      cancel();
    }
    if (_ownsClient) client.close();
  }

  /// One attempt at a request: connecting, sending it and reading the whole
  /// response body, none of it silent for longer than [requestTimeout].
  ///
  /// An attempt that runs out of time is aborted. Without that its request
  /// stayed in flight after the transport had given up on it, and so did its
  /// connection — one more open socket for every timeout. It fails with a
  /// [_Stalled] that says whether the connection was there.
  Future<http.Response> _attempt(
    String method,
    Uri url,
    Map<String, String> headers, {
    Uint8List? bodyBytes,
    bool gzipped = false,
  }) async {
    if (_closed) throw _closedError;
    final limit = requestTimeout;
    final abort = Completer<void>();
    final stalled = Completer<Never>();
    // Its error is read by the waits below; a silence that ends the attempt
    // between them must not be an unhandled error.
    stalled.future.ignore();
    Timer? watchdog;
    DateTime? lastHeard;
    var established = false;
    var over = false;

    void armWatchdog(Duration delay) {
      watchdog?.cancel();
      watchdog = Timer(delay, () {
        if (over || stalled.isCompleted) return;
        final now = clock.now();
        final silence = now.difference(lastHeard!);
        // Activity happened since this timer was armed (or the clock stepped
        // backward): re-arm for the remaining silence window instead of
        // cancelling and allocating a new Timer on every streamed chunk.
        if (silence < limit!) {
          if (silence.isNegative) lastHeard = now;
          armWatchdog(silence.isNegative ? limit : limit - silence);
          return;
        }
        // The silence first: the abort makes the request fail too, and the
        // attempt is to fail with what happened to it.
        stalled.completeError(_Stalled(limit, established: established));
        if (!abort.isCompleted) abort.complete();
      });
    }

    // Something was sent or received: record the timestamp without churning
    // watchdog timers on every chunk.
    void heard() {
      if (limit == null || over || stalled.isCompleted) return;
      lastHeard = clock.now();
      if (watchdog == null) armWatchdog(limit);
    }

    void cancelOnClose() {
      over = true;
      watchdog?.cancel();
      if (!stalled.isCompleted) stalled.completeError(_closedError);
      if (!abort.isCompleted) abort.complete();
    }

    final request =
        _TimedRequest(
            method,
            url,
            abortTrigger: abort.future,
            onSent: () {
              established = true;
              heard();
            },
          )
          // Writes handle safe 307/308 same-origin redirects in `_redirectOf`.
          // Leaving `followRedirects = true` on `POST` lets `dart:io` follow
          // `303 See Other` as a `GET` (even cross-origin) and silently drop
          // the write.
          ..followRedirects = method == 'GET' || method == 'HEAD'
          ..headers.addAll(headers);
    if (bodyBytes != null) {
      if (gzipped) request.headers['Content-Encoding'] = 'gzip';
      request.bodyBytes = bodyBytes;
    }

    Future<http.StreamedResponse>? sent;
    http.StreamedResponse? answered;
    _cancelOnClose.add(cancelOnClose);
    try {
      heard();
      sent = client.send(request);
      // Still bounded for a client that cannot abort: the attempt fails on
      // time, and the request is left to that client.
      final response = await Future.any([sent, stalled.future]);
      answered = response;
      heard();
      final cap = maxResponseBytes;
      TransportException tooLarge() => TransportException(
        'The answer to $method ${url.path} is larger than maxResponseBytes '
        '($cap bytes): it was not read. Raise maxResponseBytes, or ask for '
        'fewer rows at a time (SyncConfig.pageSize)',
        statusCode: response.statusCode,
      );
      if (cap != null && (response.contentLength ?? 0) > cap) {
        // Not read at all, and the connection let go — by a client that
        // cannot abort as well.
        if (!abort.isCompleted) abort.complete();
        unawaited(response.stream.listen(null).cancel());
        throw tooLarge();
      }
      final bytes = BytesBuilder(copy: false);
      final read = Completer<void>();
      late final StreamSubscription<List<int>> subscription;
      subscription = response.stream.listen(
        (part) {
          bytes.add(part);
          heard();
          if (cap != null && bytes.length > cap && !read.isCompleted) {
            // Not read on, and the connection let go.
            read.completeError(tooLarge());
            unawaited(subscription.cancel());
            if (!abort.isCompleted) abort.complete();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!read.isCompleted) read.completeError(error, stackTrace);
        },
        onDone: () {
          if (!read.isCompleted) read.complete();
        },
        cancelOnError: true,
      );
      try {
        await Future.any([read.future, stalled.future]);
      } finally {
        if (!read.isCompleted) unawaited(subscription.cancel());
      }
      return http.Response.bytes(
        bytes.takeBytes(),
        response.statusCode,
        request: response.request,
        headers: response.headers,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase,
      );
    } on Object catch (e) {
      // An answer that comes after the attempt gave up on it (timeout or
      // close) is read by nobody: its connection is let go.
      if (sent != null && answered == null && (e is _Stalled || _closed)) {
        unawaited(
          sent.then(
            (late) => late.stream.listen(null).cancel(),
            onError: (Object _) {},
          ),
        );
      }
      rethrow;
    } finally {
      over = true;
      watchdog?.cancel();
      _cancelOnClose.remove(cancelOnClose);
    }
  }

  /// URL below [base] for a developer-supplied [path]: a kind or a configured
  /// endpoint such as [batchPath], which may contain `/`.
  Uri _url(String path, [Map<String, String>? query]) =>
      _resolve(path.split('/'), query);

  /// URL of a single entity.
  ///
  /// [id] is user data, so it is always encoded as exactly one path segment.
  /// Interpolating it raw let `a#b` lose its fragment (request hits `a`),
  /// `a?b` become a query, `a/b` a different route, and `..` resolve to the
  /// parent — a `DELETE` against the collection root.
  ///
  /// Throws a [TransportException] for ids no encoding can make safe: RFC 3986
  /// treats `%2E%2E` exactly like `..`, and an empty id is the collection.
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
    final parameters = {...base.queryParameters, ...?query};
    return base.replace(
      pathSegments: [
        ...base.pathSegments.where((segment) => segment.isNotEmpty),
        ...segments.where((segment) => segment.isNotEmpty),
      ],
      // `null` keeps whatever [base] carries (nothing, when this is empty).
      queryParameters: parameters.isEmpty ? null : parameters,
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
  ///
  /// A push is keyed by the op's id. A force push is another request — it
  /// has no base version, and after a merge another body — and gets a key of
  /// its own, `{opId}:force:{fingerprint of the body}`. It used to carry the
  /// op's key: a server that stores its answers by key, 409s included,
  /// replayed the rejection, and the conflict could never be resolved.
  String _idempotencyKey(
    Op op, {
    required bool force,
    List<int> bodyBytes = const [],
  }) => force ? '${op.opId}:force:${_fingerprint(bodyBytes)}' : op.opId;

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

    final res = await _withRetry(
      'GET',
      _url(kind, params),
      headers: _headers(auth),
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final text = res.body;
      final Object? body;
      try {
        body = jsonDecode(text);
      } on FormatException catch (e, st) {
        throw TransportException.parseError(text, e, st);
      }
      // A page that is not the documented object — a list, an `items` that
      // is not one — used to escape as a TypeError, outside the
      // SyncException hierarchy, at every sync of the kind.
      if (body is! Map<String, Object?>) {
        throw TransportException.parseError(
          text,
          const FormatException('A page is a JSON object with "items"'),
        );
      }
      final items = switch (body['items']) {
        null => const <Map<String, Object?>>[],
        final List<Object?> items => items.cast<Map<String, Object?>>(),
        _ => throw TransportException.parseError(
          text,
          const FormatException('The page\'s "items" is not a list'),
        ),
      };
      if (_subMicrosecondVersion(body['items'])
          case (final id, final version)?) {
        throw TransportException.parseError(
          text,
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
      // The token is the server's to make up: a number names the next page
      // as well as a string does.
      final next = switch (body['nextPageToken']) {
        null => null,
        final String token => token,
        final num token => '$token',
        _ => throw TransportException.parseError(
          text,
          const FormatException('The page\'s "nextPageToken" is not a string'),
        ),
      };
      return PullPage(items: items, nextPageToken: next);
    }
    throw _httpError(res);
  }

  /// The first of [rows] whose version — `updated_at` / `updatedAt`, as a
  /// string — is finer than a microsecond, as (its id, its version); null
  /// when there is none.
  ///
  /// A seventh fractional digit or later that is not `0` is what makes it
  /// finer: `.1234560Z` (.NET's round-trip format of a microsecond value)
  /// is a microsecond. A server that keeps nanoseconds — Go's `time.Now()`,
  /// Java's `Instant.now()` — used to make every edit a conflict with its own
  /// base, silently: Dart's `DateTime` drops the digits past the sixth.
  static (Object?, String)? _subMicrosecondVersion(Object? rows) {
    if (rows is! List<Object?>) return null;
    for (final row in rows) {
      if (row is! Map<String, Object?>) continue;
      for (final field in SyncFields.updatedAtFields) {
        final version = row[field];
        if (version is! String) continue;
        final digits = _fraction.firstMatch(version)?.group(1);
        if (digits != null &&
            digits.length > 6 &&
            digits.substring(6).contains(_nonZero)) {
          return (row[SyncFields.id], version);
        }
      }
    }
    return null;
  }

  /// The fractional digits of the seconds of an ISO 8601 time.
  static final _fraction = RegExp(r':\d\d[.,](\d+)');

  static final _nonZero = RegExp('[1-9]');

  /// Pushes operations to the server.
  ///
  /// If [enableBatch] is true, uses batch API.
  /// If [pushConcurrency] > 1, sends requests in parallel.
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

    final results = <OpPushResult>[];
    // Set once a result shows that no other op can get through either.
    PushError? blocked;

    if (pushConcurrency > 1) {
      // Parallel push in chunks
      for (var i = 0; i < ops.length; i += pushConcurrency) {
        final end = (i + pushConcurrency < ops.length)
            ? i + pushConcurrency
            : ops.length;
        final chunk = ops.sublist(i, end);

        if (blocked != null) {
          results.addAll(chunk.map((op) => _notAttempted(op, blocked!)));
          continue;
        }

        final chunkResults = await Future.wait(
          chunk.map((op) async {
            final result = await _pushSingleOp(op, auth);
            return OpPushResult(opId: op.opId, result: result);
          }),
        );
        results.addAll(chunkResults);
        blocked = _firstBlocking(chunkResults.map((r) => r.result));
      }
    } else {
      // Sequential push
      for (final op in ops) {
        if (blocked != null) {
          results.add(_notAttempted(op, blocked));
          continue;
        }
        final result = await _pushSingleOp(op, auth);
        results.add(OpPushResult(opId: op.opId, result: result));
        blocked = _firstBlocking([result]);
      }
    }

    return BatchPushResult(results: results);
  }

  /// The first of [results] that says the remaining ops would fail the same
  /// way: the network is gone (after all retries), or the token — the same
  /// one for the whole batch — was rejected.
  ///
  /// Sending them anyway costs every op its own retries and timeouts: with
  /// the defaults more than half a minute per op, for a queue that cannot go
  /// anywhere. A `403` or a `5xx` may be about one op and does not stop the
  /// batch; nor does a [requestTimeout] once the connection was there — a
  /// write too big for the link, a slow answer — which used to hold every
  /// op behind it.
  PushError? _firstBlocking(Iterable<PushResult> results) {
    for (final result in results) {
      if (result is! PushError) continue;
      final error = result.error;
      if (error case NetworkException(cause: _Stalled(established: true))) {
        continue;
      }
      if (error is NetworkException ||
          (error is TransportException && error.statusCode == 401)) {
        return result;
      }
    }
    return null;
  }

  OpPushResult _notAttempted(Op op, PushError blocked) =>
      OpPushResult(opId: op.opId, result: blocked);

  static final _jsonUtf8 = JsonUtf8Encoder();
  static final _batchPrefixBytes = utf8.encode('{"ops":[');
  static final _batchSuffixBytes = utf8.encode(']}');
  static const _commaByte = 0x2c;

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

  Future<BatchPushResult> _pushBatch(List<Op> ops, String auth) async {
    final resultsById = <String, OpPushResult>{};

    Future<void> sendChunk(({List<Op> ops, Uint8List body}) chunk) async {
      final batchRes = await _pushBatchChunk(chunk.ops, chunk.body, auth);
      for (final r in batchRes.results) {
        resultsById[r.opId] = r;
      }
    }

    try {
      if (pushConcurrency > 1) {
        final group = <({List<Op> ops, Uint8List body})>[];
        Future<void> flushGroup() async {
          await Future.wait([for (final chunk in group) sendChunk(chunk)]);
          group.clear();
        }

        for (final chunk in _batchChunks(ops, onEncodeError: resultsById)) {
          group.add(chunk);
          if (group.length == pushConcurrency) await flushGroup();
        }
        if (group.isNotEmpty) await flushGroup();
      } else {
        for (final chunk in _batchChunks(ops, onEncodeError: resultsById)) {
          await sendChunk(chunk);
        }
      }
    } on SyncException {
      rethrow;
    } catch (e, st) {
      throw NetworkException.fromError(e, st);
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
    if (switch (op) {
          UpsertOp(:final baseUpdatedAt) => baseUpdatedAt,
          DeleteOp(:final baseUpdatedAt) => baseUpdatedAt,
        }
        case final base?)
      'baseUpdatedAt': base.toUtc().toIso8601String(),
  });

  Future<BatchPushResult> _pushBatchChunk(
    List<Op> chunk,
    Uint8List bodyBytes,
    String auth,
  ) async {
    final uri = _url(batchPath);
    final res = await _withRetry(
      'POST',
      uri,
      headers: _headers(auth),
      bodyBytes: bodyBytes,
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final decoded = jsonDecode(res.body) as Map<String, Object?>;
      final resultsJson =
          (decoded['results'] as List?)?.cast<Map<String, Object?>>() ?? [];

      // Build result map for fast lookup
      final resultsMap = <String, OpPushResult>{};
      for (final item in resultsJson) {
        final opRes = _parseBatchItem(item);
        resultsMap[opRes.opId] = opRes;
      }

      // Build final list while preserving original op order within chunk
      final results = chunk.map((op) {
        if (resultsMap.containsKey(op.opId)) {
          return resultsMap[op.opId]!;
        }
        // If server did not return a result for this operation
        return OpPushResult(
          opId: op.opId,
          result: PushError(
            TransportException('No result for op ${op.opId} in batch response'),
          ),
        );
      }).toList();

      return BatchPushResult(results: results);
    }

    if (res.statusCode >= 300 && res.statusCode < 400) {
      throw _notFollowed(
        res.statusCode,
        request: 'POST ${uri.path}',
        location: res.headers['location'],
        body: res.body,
      );
    }

    throw _httpError(res);
  }

  OpPushResult _parseBatchItem(Map<String, Object?> item) {
    final opId = item['opId'] as String;
    final statusCode = item['statusCode'];

    if (statusCode is! int) {
      // The status is the one thing that says what became of the op. A
      // result without one used to count as a 200: the op was acknowledged
      // and dropped from the queue whether the server had applied it or not.
      return OpPushResult(
        opId: opId,
        result: PushError(
          TransportException.parseError(
            jsonEncode(item),
            FormatException(
              'Batch result of op $opId has no integer statusCode',
            ),
          ),
        ),
      );
    }

    return OpPushResult(
      opId: opId,
      result: _classify(
        statusCode,
        success: () => PushSuccess(
          serverData: _record(item['data']),
          serverVersion: item['version']?.toString(),
        ),
        conflict: () => _parseConflictMap(
          (item['error'] as Map<String, Object?>?) ?? item,
          status: statusCode,
        ),
        errorBody: () => _batchItemError(item),
      ),
    );
  }

  /// What the status of a write says about it — one reading for a push, a
  /// delete and a batch item, which had a ladder each and had drifted
  /// apart:
  ///
  /// * `2xx` — done ([success]);
  /// * `3xx` — a redirect that was not followed ([_redirectOf] says which
  ///   are): the API is elsewhere, which says nothing about the op;
  /// * `404` — the server has no such record;
  /// * `409`, `412 Precondition Failed`, `428 Precondition Required` — a
  ///   conflict ([conflict]): the server says the op's base version is not
  ///   its version, the latter two when it checks versions with HTTP
  ///   preconditions (see [sendIfMatch]);
  /// * anything else — an error of the op, with its status.
  ///
  /// [request] (`PUT /todos/1`) and [location] name the write and where a
  /// `3xx` sent it, for the error's message.
  PushResult _classify(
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
      _notFollowed(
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

  /// The error of a write answered with a redirect it did not follow.
  ///
  /// A [NetworkException] — the API was not where the write went, which is
  /// nothing the op can be blamed for: it is not counted against the op, and
  /// the rest of the push is held back, as every write would meet the same
  /// redirect. It used to be an error of the op: five syncs, and every write
  /// queued behind an API that moved was parked as stuck.
  NetworkException _notFollowed(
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

  /// How many redirects of one request are followed at most — as many as
  /// `package:http` follows for a `GET`.
  static const _maxRedirects = 5;

  /// Where a `307` or `308` answer [res] to a write sends it — the same
  /// method, body and headers, to another URL (RFC 9110 §15.4.8, §15.4.9) —
  /// when that is on the origin of [url]; null for anything else.
  ///
  /// `_attempt` disables `followRedirects` on writes (`PUT`, `DELETE`, `POST`)
  /// so `dart:io` never silently follows a `303` as a `GET` (a `GET` or `HEAD`
  /// is still followed by the client). Another origin is not followed: the
  /// request carries the credentials, which go where [base] points only. Nor
  /// is a `301`, `302` or `303`, after which a client may send the write again
  /// as a `GET`.
  Uri? _redirectOf(String method, Uri url, http.Response res) {
    if (method == 'GET' || method == 'HEAD') return null;
    if (res.statusCode != 307 && res.statusCode != 308) return null;
    final location = res.headers['location']?.trim();
    if (location == null || location.isEmpty) return null;
    final Uri next;
    try {
      next = url.resolve(location);
    } on FormatException {
      return null;
    }
    final sameOrigin =
        next.scheme == url.scheme &&
        next.host.toLowerCase() == url.host.toLowerCase() &&
        next.port == url.port;
    return sameOrigin ? next : null;
  }

  /// The error of an unsuccessful [res], with the wait it asked for when it
  /// is a `429` or a `5xx` that says (`Retry-After`).
  TransportException _httpError(http.Response res) => TransportException(
    'HTTP error ${res.statusCode}',
    statusCode: res.statusCode,
    responseBody: res.body,
    retryAfter: _waitAskedBy(res),
  );

  /// What a `429` or `5xx` [res] asks to wait ([_retryAfter]); null for any
  /// other status.
  Duration? _waitAskedBy(http.Response res) =>
      _isRetryable(res.statusCode) ? _retryAfter(res) : null;

  /// The `If-Match` of a write based on [base], when [sendIfMatch] is on.
  String? _ifMatch(DateTime? base, {required bool force}) =>
      !sendIfMatch || force || base == null
      ? null
      : '"${base.toUtc().toIso8601String()}"';

  /// What a batch response says about a failed op, for the error's body.
  String? _batchItemError(Map<String, Object?> item) {
    final error = item['error'];
    return error == null ? null : jsonEncode(error);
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
    // An upsert without an id is a create: POST to the collection.
    final uri = id.isEmpty ? _url(op.kind) : _entityUrl(op.kind, id);

    // Prepare payload with _baseUpdatedAt for conflict detection
    final payload = Map<String, Object?>.from(op.payloadJson);
    if (op.baseUpdatedAt != null && !force) {
      payload['_baseUpdatedAt'] = op.baseUpdatedAt!.toUtc().toIso8601String();
    }

    // Encoded once, outside the retry loop: a payload that cannot be encoded
    // fails the same way on every attempt, and it is this op's problem — not
    // a network failure that would stop the batch and be retried forever.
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
      // A creation: nothing of the server's to base it on, so it must not
      // write over a record another device created under the same id.
      headers['If-None-Match'] = '*';
    }

    final res = await _withRetry(
      method,
      uri,
      headers: headers,
      bodyBytes: bodyBytes,
    );

    return _parseResponse(res, '$method ${uri.path}');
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

    // `baseUpdatedAt` can also be sent for delete
    Map<String, String>? queryParams;
    if (op.baseUpdatedAt != null && !force) {
      queryParams = {
        '_baseUpdatedAt': op.baseUpdatedAt!.toUtc().toIso8601String(),
      };
    }

    final deleteUri = _entityUrl(op.kind, op.id, queryParams);

    final res = await _withRetry('DELETE', deleteUri, headers: headers);

    final request = 'DELETE ${deleteUri.path}';
    return _classify(
      res.statusCode,
      success: () => switch (_successBody(res, request)) {
        (body: _, error: final error?) => PushError(error),
        _ => const PushSuccess(),
      },
      conflict: () => _parseConflict(res),
      errorBody: () => res.body,
      retryAfter: _waitAskedBy(res),
      request: request,
      location: res.headers['location'],
    );
  }

  /// [res], the answer to the write [request] (`PUT /todos/1`), as a
  /// [PushResult].
  PushResult _parseResponse(http.Response res, String request) => _classify(
    res.statusCode,
    success: () => switch (_successBody(res, request)) {
      (body: _, error: final error?) => PushError(error),
      (:final body, error: _) => PushSuccess(
        serverData: _record(body),
        serverVersion: res.headers['etag'],
      ),
    },
    conflict: () => _parseConflict(res),
    errorBody: () => res.body,
    retryAfter: _waitAskedBy(res),
    request: request,
    location: res.headers['location'],
  );

  /// The body of [res], a `2xx` answer to the write [request], decoded —
  /// null when it has none — or the error that says the answer is not the
  /// API's.
  ///
  /// A `2xx` whose body is not JSON comes from something between the app and
  /// the API: a captive portal's sign-in page, a proxy's, a static host that
  /// serves its `index.html` at every path. It used to be a success without
  /// a version: the op left the queue, and the server never had it. It is a
  /// [NetworkException] — the API was not reached, which says nothing about
  /// the op — so it is not counted against the op, and the rest of the push
  /// is held back: every request would meet the same page. The label does
  /// not decide: JSON labelled `text/html` (PHP's `echo json_encode`,
  /// Django's `HttpResponse`) is the API's answer, as it is to a pull; the
  /// message of a body that is not JSON names it. An empty body is an answer
  /// whatever its label (a `204`).
  ({Object? body, NetworkException? error}) _successBody(
    http.Response res,
    String request,
  ) {
    if (res.bodyBytes.isEmpty) return (body: null, error: null);
    final text = res.body;
    try {
      // A byte order mark in front of JSON is still JSON.
      return (
        body: jsonDecode(text.startsWith('\uFEFF') ? text.substring(1) : text),
        error: null,
      );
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
          responseBody: text,
        ),
      ),
    );
  }

  /// Turns a conflict response (`409`, `412`, `428`) into a [PushConflict],
  /// or into a [PushError] when the response does not carry the server's
  /// record.
  PushResult _parseConflict(http.Response res) {
    final text = res.body;
    Object? body;
    try {
      body = text.isEmpty ? null : jsonDecode(text);
    } on FormatException {
      body = null;
    }
    return _parseConflictMap(
      body is Map<String, Object?> ? body : const {},
      status: res.statusCode,
      headerEtag: res.headers['etag'],
      rawBody: text,
    );
  }

  /// A conflict can only be resolved against the record the server holds.
  ///
  /// Without one the transport used to invent `serverData: {}` stamped with
  /// `DateTime.now()`: the server looked unconditionally newer, so
  /// `serverWins` / `lastWriteWins` wrote an empty entity over the local row,
  /// and `autoPreserve` force-pushed a merge built from local data alone. A
  /// 409 without a usable record is reported as the protocol error it is; the
  /// op stays queued and is retried.
  PushResult _parseConflictMap(
    Map<String, Object?> body, {
    required int status,
    String? headerEtag,
    String? rawBody,
  }) {
    final serverData = _conflictRecord(body);
    if (serverData == null) {
      return PushError(
        TransportException.httpError(status, rawBody ?? jsonEncode(body)),
      );
    }

    return PushConflict(
      serverData: serverData,
      // A record without a usable timestamp is still the server's record;
      // "now" keeps the long-standing behaviour of treating it as current.
      serverTimestamp:
          _conflictTimestamp(body, serverData) ?? DateTime.now().toUtc(),
      serverVersion:
          body['version']?.toString() ??
          serverData['version']?.toString() ??
          headerEtag,
    );
  }

  /// The server's record, in the documented order: `current`, `serverData`,
  /// then the body as a whole — when it is a [_record].
  Map<String, Object?>? _conflictRecord(Map<String, Object?> body) {
    for (final key in const ['current', 'serverData']) {
      final nested = body[key];
      if (nested is Map<String, Object?> && nested.isNotEmpty) return nested;
    }
    return _record(body);
  }

  /// [value] when it is a record the engine can take for the entity's row:
  /// an object with an id or an `updatedAt` field. An error envelope such as
  /// `{"error": "…"}` is not one.
  ///
  /// A successful write used to pass any object on as the server's row —
  /// `{"ok": true}`, a `{"data": …}` envelope, `{}`. The engine could not
  /// read it, the acknowledgement of the whole batch was rolled back, and
  /// the kind's push, and with it its pull, failed on every sync from then
  /// on. Without a record a write is a success without a version, like a
  /// `204`: the next pull brings the row.
  Map<String, Object?>? _record(Object? value) {
    if (value is! Map<String, Object?>) return null;
    final looksLikeEntity =
        SyncFields.idFields.any(value.containsKey) ||
        SyncFields.updatedAtFields.any(value.containsKey);
    return looksLikeEntity ? value : null;
  }

  DateTime? _conflictTimestamp(
    Map<String, Object?> body,
    Map<String, Object?> serverData,
  ) {
    final raw =
        body['serverTimestamp'] ??
        serverData[SyncFields.updatedAt] ??
        serverData[SyncFields.updatedAtSnake];
    if (raw == null) return null;
    try {
      return parseServerTimestamp(raw);
    } on FormatException {
      return null;
    }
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

      final res = await _withRetry('GET', uri, headers: _headers(auth));

      if (res.statusCode == 200) {
        final text = res.body;
        final Map<String, Object?> data;
        try {
          data = jsonDecode(text) as Map<String, Object?>;
        } on FormatException catch (e, st) {
          return FetchError(TransportException.parseError(text, e, st), st);
        }
        final version = res.headers['etag'];
        return FetchSuccess(data: data, version: version);
      }

      if (res.statusCode == 404) {
        return const FetchNotFound();
      }

      return FetchError(_httpError(res));
    } on FormatException catch (e, st) {
      return FetchError(TransportException.parseError('', e, st), st);
    } on SyncException catch (e, st) {
      return FetchError(e, st);
    } catch (e, st) {
      return FetchError(NetworkException.fromError(e, st), st);
    }
  }

  /// Sends a request until its answer is not worth retrying or the retries
  /// are used up.
  ///
  /// Every attempt is the same request — the same [headers], the
  /// `X-Idempotency-Key` included — so that a server which already applied
  /// it can tell. The credentials are the exception: a request answered
  /// `401` is sent once more with renewed ones ([refreshToken]), which is
  /// not counted as a retry, and a request whose credentials were renewed
  /// meanwhile for another one carries the new ones from the start. A write
  /// answered `307` or `308` to the same origin is sent there, as it was
  /// ([_redirectOf]); that is not a retry either.
  Future<http.Response> _withRetry(
    String method,
    Uri url, {
    required Map<String, String> headers,
    Uint8List? bodyBytes,
  }) async {
    if (_closed) throw _closedError;
    // Compress once per logical request so retries and redirects reuse the
    // same wire payload without repeating gzip work.
    var wireBytes = bodyBytes;
    var gzipped = false;
    if (wireBytes != null &&
        compressRequests &&
        wireBytes.length >= compressionThresholdBytes) {
      final encoded = await gzipCompress(wireBytes);
      if (encoded != null && encoded.length < wireBytes.length) {
        wireBytes = encoded;
        gzipped = true;
      }
    }

    var attempt = 0;
    var delay = backoffMin;
    var renewed = false;
    var target = url;
    var redirects = 0;

    while (true) {
      if (_closed) break;
      attempt++;
      _useRenewedAuth(headers);
      try {
        final res = await _attempt(
          method,
          target,
          headers,
          bodyBytes: wireBytes,
          gzipped: gzipped,
        );
        if (_redirectOf(method, target, res) case final next?
            when redirects < _maxRedirects) {
          redirects++;
          target = next;
          attempt--;
          continue;
        }
        if (res.statusCode == 401 && !renewed) {
          renewed = true;
          if (await _renewAuth(headers)) {
            attempt--;
            continue;
          }
          if (_closed) break;
          return res;
        }
        if (_isRetryable(res.statusCode)) {
          final asked = _retryAfter(res);
          // A server that asks for longer than this transport waits between
          // attempts is not asked again inside this call: the request fails
          // now, carrying the wait (`TransportException.retryAfter`), and the
          // engine comes back when the server allows. The wait used to be cut
          // to backoffMax, and the retry went out before it was allowed.
          if (attempt > maxRetries || (asked != null && asked > backoffMax)) {
            return res;
          }
          if (!await _sleep(
            asked == null ? delay : _clamp(asked, backoffMin, backoffMax),
          )) {
            break;
          }
          delay = _nextBackoff(delay);
          continue;
        }
        return res;
      } on TransportException {
        // An answer larger than maxResponseBytes: the same request gets the
        // same answer.
        rethrow;
      } catch (e, st) {
        if (_closed) break;
        if (attempt > maxRetries) {
          throw NetworkException(
            'Request failed after $attempt attempts',
            e,
            st,
          );
        }
        if (!await _sleep(delay)) break;
        delay = _nextBackoff(delay);
      }
    }

    throw _closedError;
  }

  /// Sleeps [delay] before the next retry; returns `false` if [close] cancels
  /// the wait early, and avoids timer allocation for non-positive delays.
  Future<bool> _sleep(Duration delay) {
    if (_closed) return Future<bool>.value(false);
    if (delay <= Duration.zero) return Future<bool>.value(true);
    final completer = Completer<bool>();
    late final Timer timer;
    void cancel() {
      timer.cancel();
      if (!completer.isCompleted) completer.complete(false);
    }

    _cancelOnClose.add(cancel);
    timer = Timer(delay, () {
      _cancelOnClose.remove(cancel);
      if (!completer.isCompleted) completer.complete(true);
    });
    return completer.future;
  }

  bool _isRetryable(int code) => code == 429 || (code >= 500 && code < 600);

  /// Rejected credentials replaced by [_renewedAuth] (capped to stay bounded
  /// on long-lived transports while tracking chained rotations in one `push`).
  final Set<String> _replacedAuths = {};
  String? _renewedAuth;

  /// The renewal under way and the credentials it is replacing.
  ({String? rejected, Future<String?> future})? _renewing;

  /// Puts renewed credentials into [headers] when the ones they carry were
  /// renewed already, for another request.
  void _useRenewedAuth(Map<String, String> headers) {
    final renewed = _renewedAuth;
    final current = headers['Authorization'];
    if (renewed != null && current != null && _replacedAuths.remove(current)) {
      _replacedAuths.add(current);
      headers['Authorization'] = renewed;
    }
  }

  void _recordReplaced(String rejected, String fresh) {
    _replacedAuths.remove(fresh);
    if (!_replacedAuths.contains(rejected) && _replacedAuths.length >= 16) {
      _replacedAuths.remove(_replacedAuths.first);
    }
    _replacedAuths.add(rejected);
    _renewedAuth = fresh;
  }

  /// Renews the credentials [headers] carry after a `401`; whether they
  /// changed, and so whether the request is worth sending again.
  Future<bool> _renewAuth(Map<String, String> headers) async {
    final rejected = headers['Authorization'];
    while (true) {
      if (_closed) return false;
      final renewed = _renewedAuth;
      if (renewed != null &&
          renewed != rejected &&
          _replacedAuths.contains(rejected)) {
        headers['Authorization'] = renewed;
        return true;
      }
      if (_renewing case final pending?) {
        final fresh = await pending.future;
        if (_closed) return false;
        if (fresh != null && fresh != rejected) {
          if (rejected != null && fresh == _renewedAuth) {
            _recordReplaced(rejected, fresh);
          }
          headers['Authorization'] = fresh;
          return true;
        }
        // If this in-flight renewal was already for our rejected token (or
        // failed to produce any usable token), do not trigger another refresh.
        if (pending.rejected == rejected || fresh == null) return false;
        // Otherwise an older token's renewal yielded our already-rejected
        // token: loop to renew [rejected] (coalescing with any peer).
        continue;
      }
      late final ({String? rejected, Future<String?> future}) entry;
      entry = (
        rejected: rejected,
        future: _renew(rejected).whenComplete(() {
          if (identical(_renewing, entry)) _renewing = null;
        }),
      );
      _renewing = entry;
      final fresh = await entry.future;
      if (_closed || fresh == null || fresh == rejected) return false;
      headers['Authorization'] = fresh;
      return true;
    }
  }

  Future<String?> _renew(String? rejected) async {
    try {
      final raw = (refreshToken ?? token)();
      final fresh = raw is String ? raw : await raw;
      if (fresh != rejected) {
        if (rejected != null) _recordReplaced(rejected, fresh);
        return fresh;
      }
    } on Object {
      // No new credentials: the request fails with the 401 it got.
    }
    _replacedAuths.clear();
    _renewedAuth = null;
    return null;
  }

  /// How long [res] asks to wait before the next attempt: its `Retry-After`
  /// in seconds or as an HTTP-date (RFC 9110 §10.2.3), never less than zero.
  /// Null when it says neither.
  ///
  /// A date is measured from the response's own `Date` when it has one, so
  /// that a device clock that is off does not shorten or stretch the wait.
  Duration? _retryAfter(http.Response res) {
    final value = res.headers['retry-after'];
    if (value == null) return null;

    final seconds = int.tryParse(value.trim());
    if (seconds != null) {
      return seconds < 0 ? Duration.zero : Duration(seconds: seconds);
    }

    final until = _httpDate(value);
    if (until == null) return null;
    final now = _httpDate(res.headers['date'] ?? '') ?? DateTime.now().toUtc();
    final wait = until.difference(now);
    return wait.isNegative ? Duration.zero : wait;
  }

  Duration _clamp(Duration value, Duration min, Duration max) {
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }

  Duration _nextBackoff(Duration d) {
    final next = d * 2;
    return next > backoffMax ? backoffMax : next;
  }

  /// Checks server health.
  ///
  /// Makes a GET request to `/health`.
  /// Returns `true` if server responds with 2xx status.
  @override
  Future<bool> health() async {
    if (_closed) return false;
    try {
      final rawAuth = token();
      final auth = rawAuth is String ? rawAuth : await rawAuth;
      final res = await _attempt('GET', _url('health'), _headers(auth));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}

/// FNV-1a (32 bit) of [bytes], as 8 hex digits.
///
/// Stable across runs, platforms and Dart versions, which `String.hashCode`
/// is not. The multiplication by the FNV prime (2^24 + 403) is split in two
/// so that it stays exact on the web, where an int is a double.
String _fingerprint(List<int> bytes) {
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash ^= byte;
    hash = (((hash << 24) & 0xffffffff) + hash * 403) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// An HTTP-date in the form RFC 9110 §5.6.7 has senders generate
/// (IMF-fixdate, `Sun, 06 Nov 1994 08:49:37 GMT`), or null. The two obsolete
/// forms are not read.
DateTime? _httpDate(String value) {
  final match = _imfFixdate.firstMatch(value.trim());
  if (match == null) return null;
  final month = _months.indexOf(match[2]!) + 1;
  if (month == 0) return null;
  int field(int group) => int.parse(match[group]!);
  return DateTime.utc(field(3), month, field(1), field(4), field(5), field(6));
}

final _imfFixdate = RegExp(
  r'^[A-Z][a-z]{2}, (\d{2}) ([A-Z][a-z]{2}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
);

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// A request whose body is handed over in parts, telling [onSent] when the
/// first is asked for — the connection is there — and after each one the
/// connection took: what [RestTransport.requestTimeout] counts as sent.
///
/// Still an [http.Request]: a client of the app's own that reads
/// `request.body` (a log, an interceptor) reads it as before.
final class _TimedRequest extends http.Request with http.Abortable {
  _TimedRequest(
    super.method,
    super.url, {
    required this.abortTrigger,
    required this.onSent,
  });

  @override
  final Future<void>? abortTrigger;

  final void Function() onSent;

  /// How much of the body is handed over at a time.
  static const _part = 64 * 1024;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_parts(bodyBytes));
  }

  Stream<List<int>> _parts(Uint8List body) async* {
    onSent();
    for (var start = 0; start < body.length; start += _part) {
      yield Uint8List.sublistView(
        body,
        start,
        math.min(start + _part, body.length),
      );
      onSent();
    }
  }
}

/// An attempt that sent and received nothing for [duration]: while getting
/// a connection, or once it was [established].
final class _Stalled extends TimeoutException {
  _Stalled(Duration limit, {required this.established})
    : super(
        established
            ? 'Nothing sent or received for $limit'
            : 'No connection within $limit',
        limit,
      );

  /// Whether the connection was there: the request was being sent, or
  /// answered.
  final bool established;
}
