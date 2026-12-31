import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/src/internal/auth_token_renewer.dart';
import 'package:offline_first_sync_drift_rest/src/internal/gzip_codec.dart';

/// Executes HTTP attempts with idle-activity timeouts, response-size bounds,
/// optional gzip compression, same-origin write redirects, `401` token renewal,
/// and `Retry-After` / exponential backoff retries.
final class HttpRequestRunner {
  HttpRequestRunner({
    required this.client,
    required this.ownsClient,
    required this.authRenewer,
    required this.backoffMin,
    required this.backoffMax,
    required this.maxRetries,
    required this.requestTimeout,
    required this.maxResponseBytes,
    required this.compressRequests,
    required this.compressionThresholdBytes,
  });

  static const _closedError = NetworkException('RestTransport is closed');

  /// How many redirects of one request are followed at most — as many as
  /// `package:http` follows for a `GET`.
  static const _maxRedirects = 5;

  /// Largest discarded retry/redirect response body drained to preserve an
  /// HTTP/1.1 Keep-Alive socket; larger or unknown-length bodies are aborted
  /// immediately without buffering into memory.
  static const _maxDrainDiscardBytes = 4096;

  final http.Client client;
  final bool ownsClient;
  final AuthTokenRenewer authRenewer;
  final Duration backoffMin;
  final Duration backoffMax;
  final int maxRetries;
  final Duration? requestTimeout;
  final int? maxResponseBytes;
  final bool compressRequests;
  final int compressionThresholdBytes;

  bool _closed = false;
  final Set<void Function()> _cancelOnClose = {};

  bool get isClosed => _closed;

  void close() {
    if (_closed) return;
    _closed = true;
    final pending = _cancelOnClose.toList();
    _cancelOnClose.clear();
    for (final cancel in pending) {
      cancel();
    }
    if (ownsClient) client.close();
  }

  /// Sends a request until its answer is not worth retrying or retries are
  /// exhausted.
  Future<http.Response> withRetry(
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

    var attemptNumber = 0;
    var delay = backoffMin;
    var renewed = false;
    var target = url;
    var redirects = 0;

    while (true) {
      if (_closed) break;
      attemptNumber++;
      authRenewer.applyRenewed(headers);

      bool willDiscardBody(int statusCode, Map<String, String> resHeaders) {
        if (redirects < _maxRedirects &&
            _redirectTarget(method, target, statusCode, resHeaders) != null) {
          return true;
        }
        if (isRetryable(statusCode) && attemptNumber <= maxRetries) {
          final asked = retryAfterHeaders(resHeaders);
          if (asked == null || asked <= backoffMax) return true;
        }
        return false;
      }

      try {
        final res = await attempt(
          method,
          target,
          headers,
          bodyBytes: wireBytes,
          gzipped: gzipped,
          willDiscardBody: willDiscardBody,
        );
        if (_redirectTarget(method, target, res.statusCode, res.headers)
            case final next? when redirects < _maxRedirects) {
          redirects++;
          target = next;
          attemptNumber--;
          continue;
        }
        if (res.statusCode == 401 && !renewed) {
          renewed = true;
          if (await authRenewer.renew(headers, isClosed: () => _closed)) {
            attemptNumber--;
            continue;
          }
          if (_closed) break;
          return res;
        }
        if (isRetryable(res.statusCode)) {
          final asked = retryAfterHeaders(res.headers);
          if (attemptNumber > maxRetries ||
              (asked != null && asked > backoffMax)) {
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
        if (attemptNumber > maxRetries) {
          throw NetworkException(
            'Request failed after $attemptNumber attempts',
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

  /// One HTTP attempt: connecting, streaming the request body, and reading
  /// (or discarding) the response body without going silent past
  /// [requestTimeout].
  Future<http.Response> attempt(
    String method,
    Uri url,
    Map<String, String> headers, {
    Uint8List? bodyBytes,
    bool gzipped = false,
    bool Function(int statusCode, Map<String, String> headers)? willDiscardBody,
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
        if (silence < limit!) {
          if (silence.isNegative) lastHeard = now;
          armWatchdog(silence.isNegative ? limit : limit - silence);
          return;
        }
        stalled.completeError(
          StalledException(limit, established: established),
        );
        if (!abort.isCompleted) abort.complete();
      });
    }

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
          // Writes handle safe 307/308 same-origin redirects in `_redirectTarget`.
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
      final response = await Future.any([sent, stalled.future]);
      answered = response;
      heard();

      // Discarded retry/redirect response: skip maxResponseBytes and avoid
      // buffering an unused error body into memory.
      if (willDiscardBody != null &&
          willDiscardBody(response.statusCode, response.headers)) {
        final contentLength = response.contentLength;
        if (contentLength != null && contentLength <= _maxDrainDiscardBytes) {
          await _drainBounded(
            response.stream,
            stalled: stalled,
            abort: abort,
            onChunk: heard,
          );
        } else {
          if (!abort.isCompleted) abort.complete();
          unawaited(response.stream.listen(null).cancel());
        }
        return http.Response.bytes(
          Uint8List(0),
          response.statusCode,
          request: response.request,
          headers: response.headers,
          isRedirect: response.isRedirect,
          persistentConnection: response.persistentConnection,
          reasonPhrase: response.reasonPhrase,
        );
      }

      final cap = maxResponseBytes;
      TransportException tooLarge() => TransportException(
        'The answer to $method ${url.path} is larger than maxResponseBytes '
        '($cap bytes): it was not read. Raise maxResponseBytes, or ask for '
        'fewer rows at a time (SyncConfig.pageSize)',
        statusCode: response.statusCode,
      );
      if (cap != null && (response.contentLength ?? 0) > cap) {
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
      if (sent != null &&
          answered == null &&
          (e is StalledException || _closed)) {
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

  /// Drains up to [_maxDrainDiscardBytes] without buffering so `dart:io` can
  /// reuse the HTTP/1.1 Keep-Alive connection; cancels and aborts if a server
  /// streams past its declared length.
  Future<void> _drainBounded(
    Stream<List<int>> stream, {
    required Completer<Never> stalled,
    required Completer<void> abort,
    required void Function() onChunk,
  }) async {
    final done = Completer<void>();
    var drained = 0;
    late final StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (part) {
        onChunk();
        drained += part.length;
        if (drained > _maxDrainDiscardBytes && !done.isCompleted) {
          done.complete();
          unawaited(sub.cancel());
          if (!abort.isCompleted) abort.complete();
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!done.isCompleted) done.completeError(error, stackTrace);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    try {
      await Future.any([done.future, stalled.future]);
    } finally {
      if (!done.isCompleted) unawaited(sub.cancel());
    }
  }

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

  static bool isRetryable(int code) =>
      code == 429 || (code >= 500 && code < 600);

  /// What a `429` or `5xx` [res] asks to wait ([retryAfterHeaders]); null for
  /// any other status.
  static Duration? waitAskedBy(http.Response res) =>
      isRetryable(res.statusCode) ? retryAfterHeaders(res.headers) : null;

  /// Parses `Retry-After` in seconds or as an HTTP-date (RFC 9110 §10.2.3),
  /// clamped to `>= Duration.zero`, using [clock] when `Date` is absent.
  static Duration? retryAfterHeaders(Map<String, String> headers) {
    final value = headers['retry-after'];
    if (value == null) return null;

    final seconds = int.tryParse(value.trim());
    if (seconds != null) {
      return seconds < 0 ? Duration.zero : Duration(seconds: seconds);
    }

    final until = _httpDate(value);
    if (until == null) return null;
    final now = _httpDate(headers['date'] ?? '') ?? clock.now().toUtc();
    final wait = until.difference(now);
    return wait.isNegative ? Duration.zero : wait;
  }

  static Uri? _redirectTarget(
    String method,
    Uri url,
    int statusCode,
    Map<String, String> headers,
  ) {
    if (method == 'GET' || method == 'HEAD') return null;
    if (statusCode != 307 && statusCode != 308) return null;
    final location = headers['location']?.trim();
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

  static Duration _clamp(Duration value, Duration min, Duration max) {
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }

  Duration _nextBackoff(Duration d) {
    final next = d * 2;
    return next > backoffMax ? backoffMax : next;
  }
}

/// An attempt that sent and received nothing for [duration]: while getting a
/// connection, or once it was [established].
final class StalledException extends TimeoutException {
  StalledException(Duration limit, {required this.established})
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

/// A request whose body is handed over in parts, telling [onSent] when the
/// first is asked for — the connection is there — and after each one the
/// connection took: what [RestTransport.requestTimeout] counts as sent.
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
