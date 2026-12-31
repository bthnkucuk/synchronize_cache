import 'dart:async';

import 'package:offline_first_sync_drift/src/exceptions.dart';

/// Whether an HTTP [statusCode] indicates a transient server or rate-limit
/// failure that may succeed on retry (`408`, `425`, `429`, and `5xx`).
bool isRetryableHttpStatus(int statusCode) =>
    statusCode == 408 ||
    statusCode == 425 ||
    statusCode == 429 ||
    (statusCode >= 500 && statusCode < 600);

/// High-level category for sync failures.
enum SyncErrorCategory {
  /// No connection, a timeout, retries used up ([NetworkException],
  /// [MaxRetriesExceededException], a `TimeoutException`).
  network,

  /// Credentials refused: a `401` or `403`.
  auth,

  /// The server failed: a `5xx`.
  server,

  /// Data that could not be read ([ParseException]).
  parse,

  /// The local database failed ([DatabaseException]).
  database,

  /// A conflict nothing resolved ([ConflictException]).
  conflict,

  /// Anything else — a `4xx` other than `401` / `403` among them.
  unknown,
}

/// Normalized error payload for UI and telemetry.
class SyncErrorInfo {
  const SyncErrorInfo({
    required this.category,
    required this.retryable,
    this.statusCode,
    this.message,
    this.retryAfter,
  });

  /// What kind of failure it is.
  final SyncErrorCategory category;

  /// Whether trying again may help without changing anything: a network
  /// failure, a `5xx`, a `408` / `425` / `429`, a conflict.
  final bool retryable;

  /// The HTTP status, for a [TransportException] that has one.
  final int? statusCode;

  /// The error's message.
  final String? message;

  /// How long the server asked to be left alone, when it said
  /// ([TransportException.retryAfter]).
  final Duration? retryAfter;

  /// Whether the failure describes the conditions an operation was sent
  /// under — no connectivity, a timeout, missing or expired credentials,
  /// rate limiting, a server that is down — rather than the operation.
  ///
  /// Such a failure is nothing the operation can be blamed for, so it does
  /// not use up its retry budget (`SyncConfig.maxOutboxTryCount`). That
  /// budget exists to get an operation the server will never accept out of
  /// the way; a device that was offline for a few sync attempts must not end
  /// up with its whole queue parked as "stuck".
  bool get isEnvironmental {
    final code = statusCode;
    return category == SyncErrorCategory.network ||
        category == SyncErrorCategory.auth ||
        (code != null && isRetryableHttpStatus(code));
  }

  static const _maxCauseDepth = 8;

  /// Sorts [error] — a [SyncException], a `TimeoutException`, anything a
  /// transport threw — into a [SyncErrorInfo].
  ///
  /// Unwraps [SyncOperationException] causes (up to [_maxCauseDepth] hops) so
  /// wrapped environmental/server/parse/database failures keep their true
  /// classification, and propagates the longest [TransportException.retryAfter]
  /// along cause chains.
  static SyncErrorInfo fromError(Object error) => _fromError(error, 0);

  static SyncErrorInfo _fromError(Object error, int depth) {
    if (error is TransportException) {
      final code = error.statusCode;
      if (code == 401 || code == 403) {
        return SyncErrorInfo(
          category: SyncErrorCategory.auth,
          retryable: false,
          statusCode: code,
          message: error.message,
        );
      }
      final isServer = code != null && code >= 500;
      return SyncErrorInfo(
        category: isServer
            ? SyncErrorCategory.server
            : SyncErrorCategory.unknown,
        retryable: code != null && isRetryableHttpStatus(code),
        statusCode: code,
        message: error.message,
        retryAfter: _maxDuration(
          error.retryAfter,
          _longestRetryAfter(error.cause, depth + 1),
        ),
      );
    }

    if (error is NetworkException ||
        error is MaxRetriesExceededException ||
        error is TimeoutException) {
      final retryAfter = error is SyncException
          ? _longestRetryAfter(error.cause, depth + 1)
          : null;
      return SyncErrorInfo(
        category: SyncErrorCategory.network,
        retryable: true,
        message: error.toString(),
        retryAfter: retryAfter,
      );
    }
    if (error is SyncOperationException) {
      final cause = error.cause;
      if (cause != null && depth < _maxCauseDepth) {
        return _fromError(cause, depth + 1);
      }
    }
    return switch (error) {
      ParseException(:final message) => SyncErrorInfo(
        category: SyncErrorCategory.parse,
        retryable: false,
        message: message,
      ),
      DatabaseException(:final message) => SyncErrorInfo(
        category: SyncErrorCategory.database,
        retryable: false,
        message: message,
      ),
      ConflictException(:final message) => SyncErrorInfo(
        category: SyncErrorCategory.conflict,
        retryable: true,
        message: message,
      ),
      _ => SyncErrorInfo(
        category: SyncErrorCategory.unknown,
        retryable: false,
        message: error.toString(),
      ),
    };
  }

  static Duration? _longestRetryAfter(Object? error, int startDepth) {
    Duration? longest;
    var current = error;
    for (
      var depth = startDepth;
      current != null && depth < _maxCauseDepth;
      depth++
    ) {
      if (current is TransportException) {
        longest = _maxDuration(longest, current.retryAfter);
      }
      current = current is SyncException ? current.cause : null;
    }
    return longest;
  }

  static Duration? _maxDuration(Duration? a, Duration? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a >= b ? a : b;
  }
}
