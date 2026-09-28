import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// How much a line of the sync log matters.
enum SyncLogLevel { info, warning, error }

/// One line of the sync log.
@immutable
final class SyncLogEntry {
  const new({
    required this.timestamp,
    required this.message,
    required this.level,
  });

  final DateTime timestamp;
  final String message;
  final SyncLogLevel level;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncLogEntry &&
          other.timestamp == timestamp &&
          other.message == message &&
          other.level == level;

  @override
  int get hashCode => Object.hash(timestamp, message, level);

  @override
  String toString() => 'SyncLogEntry(${level.name}: $message)';
}

/// What the sync of one session did, in words, newest last — what
/// `/app/sync-log` shows: every run, every conflict and how it was settled,
/// the live feed coming and going.
///
/// Only the last [maxEntries] are kept, so a long session does not grow it
/// without end. Every line is also written to the app's log (`/logs`) under
/// [LogTopic.sync], so it outlives the session there.
final class SyncLog extends CubitSignal<List<SyncLogEntry>> {
  new({DateTime Function()? clock})
    : _now = clock ?? DateTime.now,
      super(
        initialState: const [],
        options: const SignalOptions(name: 'SyncLog'),
      );

  /// How many lines are kept.
  static const maxEntries = 100;

  final DateTime Function() _now;

  /// Adds [message]. A [verbose] line is kept here and written to the app's
  /// log at debug level only — a run starting is worth a line in the sync
  /// log, and noise anywhere else.
  void add(
    String message, {
    SyncLogLevel level = SyncLogLevel.info,
    bool verbose = false,
  }) {
    log(
      LogTopic.sync,
      message,
      level: verbose
          ? LogLevel.debug
          : switch (level) {
              SyncLogLevel.info => LogLevel.info,
              SyncLogLevel.warning => LogLevel.warning,
              SyncLogLevel.error => LogLevel.error,
            },
    );
    if (isClosed) return;
    final entries = value;
    emit(
      List.unmodifiable([
        ...entries.skip(
          entries.length >= maxEntries ? entries.length - maxEntries + 1 : 0,
        ),
        SyncLogEntry(timestamp: _now(), message: message, level: level),
      ]),
    );
  }

  /// Forgets every line — the sync log's "Clear".
  void clear() {
    if (!isClosed) emit(const []);
  }
}
