/// Hook called for non-fatal info / debug log lines.
typedef SocketLog = void Function(String message);

/// Hook called with an exception the listener or a handler caught and
/// survived; [context] says what it was doing.
typedef WakeErrorHandler = void Function(
  Object error,
  StackTrace stackTrace, [
  String? context,
]);

/// The name [WakeErrorHandler] had when only the socket listener reported
/// errors.
typedef SocketErrorHandler = WakeErrorHandler;
