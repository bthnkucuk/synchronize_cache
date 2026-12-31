import 'dart:async';

import 'package:offline_first_sync_drift/src/exceptions.dart';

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

  /// Statuses with which a server says "not now" rather than "not this":
  /// request timeout, too early, too many requests.
  static const _notNowStatuses = {408, 425, 429};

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
        (code != null && (code >= 500 || _notNowStatuses.contains(code)));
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
        retryable: isServer || _notNowStatuses.contains(code),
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
        final inner = _fromError(cause, depth + 1);
        final retryAfter = _maxDuration(
          inner.retryAfter,
          _longestRetryAfter(cause, depth + 1),
        );
        return SyncErrorInfo(
          category: inner.category,
          retryable: inner.retryable,
          statusCode: inner.statusCode,
          message: inner.message ?? error.toString(),
          retryAfter: retryAfter,
        );
      }
    }
    if (error is ParseException) {
      return SyncErrorInfo(
        category: SyncErrorCategory.parse,
        retryable: false,
        message: error.message,
      );
    }
    if (error is DatabaseException) {
      return SyncErrorInfo(
        category: SyncErrorCategory.database,
        retryable: false,
        message: error.message,
      );
    }
    if (error is ConflictException) {
      return SyncErrorInfo(
        category: SyncErrorCategory.conflict,
        retryable: true,
        message: error.message,
      );
    }

    return SyncErrorInfo(
      category: SyncErrorCategory.unknown,
      retryable: false,
      message: error.toString(),
    );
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
