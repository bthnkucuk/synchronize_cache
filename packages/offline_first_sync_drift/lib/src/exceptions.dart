// Custom exceptions for synchronization.

/// Base sync exception.
///
/// All sync-related exceptions extend this sealed class.
/// Use pattern matching to handle specific exception types.
sealed class SyncException implements Exception {
  const SyncException(this.message, [this.cause, this.stackTrace]);

  /// Error description.
  final String message;

  /// Original cause of the error.
  final Object? cause;

  /// Stack trace of the original error.
  final StackTrace? stackTrace;

  /// This exception's type as it reads in a message — written out rather
  /// than taken from `runtimeType`, which is minified on the web, where a
  /// message would say `minified:Fk`.
  String get exceptionName;

  @override
  String toString() => cause == null
      ? '$exceptionName: $message'
      : '$exceptionName: $message\nCaused by: $cause';
}

/// Network error (server unavailable, timeout, etc.).
class const NetworkException(super.message, [super.cause, super.stackTrace])
    extends SyncException {
  @override
  String get exceptionName => 'NetworkException';

  /// Create from network error.
  factory fromError(Object error, [StackTrace? stackTrace]) =>
      NetworkException('Network request failed: $error', error, stackTrace);
}

/// Transport error (unexpected server response).
class TransportException extends SyncException {
  @override
  String get exceptionName => 'TransportException';

  const TransportException(
    String message, {
    this.statusCode,
    this.responseBody,
    this.retryAfter,
    Object? cause,
    StackTrace? stackTrace,
  }) : super(message, cause, stackTrace);

  /// HTTP status code.
  final int? statusCode;

  /// Response body.
  final String? responseBody;

  /// How long the server asked to be left alone (`Retry-After` on a `429` or
  /// a `503`), when it said. The engine does not retry the operation by
  /// itself before that (`SyncConfig.pushOnEnqueue`).
  final Duration? retryAfter;

  /// Create for unsuccessful HTTP response.
  factory httpError(int statusCode, [String? body]) => TransportException(
    'HTTP error $statusCode',
    statusCode: statusCode,
    responseBody: body,
  );

  /// Create for a successful HTTP response whose body could not be parsed.
  ///
  /// The HTTP layer succeeded (status was 2xx) but the response body was
  /// malformed — this is a server-side data-shape problem, not a network
  /// failure. [statusCode] is set to `0` as a sentinel meaning "no status;
  /// parse failed".
  factory parseError(String body, Object cause, [StackTrace? stackTrace]) =>
      TransportException(
        'Failed to parse response body: $cause',
        statusCode: 0,
        responseBody: body,
        cause: cause,
        stackTrace: stackTrace,
      );

  @override
  String toString() => statusCode == null
      ? 'TransportException: $message'
      : 'TransportException: $message (status: $statusCode)';
}

/// Database error.
class const DatabaseException(super.message, [super.cause, super.stackTrace])
    extends SyncException {
  @override
  String get exceptionName => 'DatabaseException';

  /// Create from database error.
  factory fromError(Object error, [StackTrace? stackTrace]) =>
      DatabaseException('Database operation failed: $error', error, stackTrace);
}

/// The database's sync belongs to another user than the one it was asked
/// for: [owner] claimed it first, [requestedBy] was refused.
///
/// A database keeps one user's queue and cursors — nothing in them says
/// whose they are — so an engine of another user on it would push the first
/// user's queued changes with its own credentials and pull its rows into the
/// first user's tables. Give every user a database of their own. Thrown by
/// `SyncDatabaseMixin.claimSyncOwner` and by an engine made with
/// `SyncEngine(owner:)` before it sends or changes anything.
///
/// A [DatabaseException]: what handles those handles this, and it is not
/// retried.
class DatabaseOwnerException extends DatabaseException {
  const DatabaseOwnerException({required this.owner, required this.requestedBy})
    : super(
        'This database is synced for "$owner", and "$requestedBy" may not '
        'sync it: its outbox and cursors are that user\'s. Give every user a '
        'database of their own.',
      );

  /// The user the database was first claimed for.
  final String owner;

  /// The user it was asked for, and refused.
  final String requestedBy;

  @override
  String get exceptionName => 'DatabaseOwnerException';
}

/// Unresolved data conflict.
class ConflictException extends SyncException {
  @override
  String get exceptionName => 'ConflictException';

  const ConflictException(
    String message, {
    required this.kind,
    required this.entityId,
    this.localData,
    this.serverData,
    Object? cause,
    StackTrace? stackTrace,
  }) : super(message, cause, stackTrace);

  /// Entity type.
  final String kind;

  /// Entity ID.
  final String entityId;

  /// Local data.
  final Map<String, Object?>? localData;

  /// Server data.
  final Map<String, Object?>? serverData;

  @override
  String toString() => 'ConflictException: $message ($kind/$entityId)';
}

/// Sync operation error (general).
class SyncOperationException extends SyncException {
  @override
  String get exceptionName => 'SyncOperationException';

  const SyncOperationException(
    String message, {
    this.phase,
    this.opId,
    Object? cause,
    StackTrace? stackTrace,
  }) : super(message, cause, stackTrace);

  /// Sync phase (push/pull).
  final String? phase;

  /// Operation ID.
  final String? opId;

  /// The message, the phase and the operation — and, as every
  /// [SyncException] says it, the cause on a line of its own. It used to be
  /// left out: a log read "Pull failed for kind=todos (phase: pull)", not the
  /// `FormatException`, the full disk or the `TypeError` behind it.
  @override
  String toString() {
    final said =
        'SyncOperationException: $message'
        '${phase == null ? '' : ' (phase: $phase)'}'
        '${opId == null ? '' : ' (opId: $opId)'}';
    return cause == null ? said : '$said\nCaused by: $cause';
  }
}

/// Maximum retry attempts exceeded.
class MaxRetriesExceededException extends SyncException {
  @override
  String get exceptionName => 'MaxRetriesExceededException';

  const MaxRetriesExceededException(
    String message, {
    required this.attempts,
    required this.maxRetries,
    Object? cause,
    StackTrace? stackTrace,
  }) : super(message, cause, stackTrace);

  /// Number of attempts made.
  final int attempts;

  /// Maximum number of attempts allowed.
  final int maxRetries;

  @override
  String toString() =>
      'MaxRetriesExceededException: $message (attempts: $attempts/$maxRetries)';
}

/// Data parsing error.
class const ParseException(super.message, [super.cause, super.stackTrace])
    extends SyncException {
  @override
  String get exceptionName => 'ParseException';

  /// Create from parsing error.
  factory fromError(Object error, [StackTrace? stackTrace]) =>
      ParseException('Failed to parse data: $error', error, stackTrace);
}
