import 'dart:async';

import 'package:docs_example/database/device_database.dart';
import 'package:search_engine/search_engine.dart';

/// The device database's search engine: every kind the device indexes, in
/// one engine — the documentation's pages (`docs`) and the app's log
/// (`logs`).
///
/// One engine per database is the engine's own rule: `start()` writes the
/// queue triggers of the tables it registers and drops the others as
/// stale, so a second engine on the same database would undo the first.
/// The docs index and the log's store share this one; whoever needs the
/// index first starts it ([start]), and a second start is the first.
final class DeviceSearch {
  new({
    required DeviceDatabase db,
    required List<SearchSource> tables,
    SearchConfig config = const SearchConfig(),
  }) : engine = SearchEngine(db: db, tables: tables, config: config) {
    // A failed start is reported to whoever waits for it, and to nobody
    // else.
    _started.future.ignore();
  }

  final SearchEngine<DeviceDatabase> engine;

  final _started = Completer<void>();
  Future<void>? _starting;
  bool _disposed = false;

  /// Attaches the engine — to nobody: the device's rows are everybody's —
  /// and lets it index what is due. Once; later calls wait for the first.
  Future<void> start() => _starting ??= _start();

  Future<void> _start() async {
    try {
      await engine.start();
      if (!_started.isCompleted) _started.complete();
    } on Object catch (error, stackTrace) {
      if (!_started.isCompleted) _started.completeError(error, stackTrace);
      rethrow;
    }
  }

  /// Completes once searches can run: the engine is attached, whether or
  /// not its first pass has finished.
  Future<void> get started => _started.future;

  /// Whether [start] has been asked for.
  bool get isStarting => _starting != null;

  /// Releases the engine for good.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    engine.dispose();
  }
}
