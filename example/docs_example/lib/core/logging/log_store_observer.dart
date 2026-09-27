import 'package:talker/talker.dart';

/// Where the log's lines are kept, as the logging core knows it: the logs
/// feature's store (`LogStore`), which writes them to the device's database.
abstract interface class LogSink {
  /// Keeps [line].
  void add(TalkerData line);
}

/// Hands every line talker writes — logs, errors, exceptions — to the
/// [LogSink] attached to it: talker's observer seam, ire's `TalkerObserver`.
///
/// Talker is set up before the database opens, so the lines written before
/// the first [attach] wait for it — the last [earlyKept] of them. A sink
/// that is detached takes nothing more, and nothing waits for the next one:
/// what an app writes while it closes is not kept.
final class LogStoreObserver extends TalkerObserver {
  new();

  /// How many lines wait for the first sink.
  static const earlyKept = 500;

  LogSink? _sink;
  List<TalkerData>? _early = [];

  /// Whether a sink takes the lines.
  bool get isAttached => _sink != null;

  /// Hands the lines to [sink] from now on — and those that waited for it.
  void attach(LogSink sink) {
    _sink = sink;
    final early = _early;
    _early = null;
    early?.forEach(sink.add);
  }

  /// [sink] takes nothing more.
  void detach(LogSink sink) {
    if (identical(_sink, sink)) _sink = null;
  }

  void _keep(TalkerData line) {
    final sink = _sink;
    if (sink != null) return sink.add(line);
    final early = _early;
    if (early == null) return;
    if (early.length >= earlyKept) early.removeAt(0);
    early.add(line);
  }

  @override
  void onLog(TalkerData log) => _keep(log);

  @override
  void onError(TalkerError err) => _keep(err);

  @override
  void onException(TalkerException err) => _keep(err);
}
