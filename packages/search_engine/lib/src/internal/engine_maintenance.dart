import 'package:meta/meta.dart';
import 'package:search_engine/src/internal/engine_drain.dart';
import 'package:search_engine/src/internal/engine_services.dart';
import 'package:search_engine/src/internal/engine_state.dart';
import 'package:search_engine/src/models/index_stats.dart';
import 'package:search_engine/src/models/stuck_document.dart';

/// What an app does to an index that works, rarely and on purpose: builds
/// kinds again, tidies or checks their tables, deals with the documents that
/// gave up, and holds indexing back while it does bulk work of its own.
@internal
final class EngineMaintenance {
  const EngineMaintenance({
    required this._state,
    required this._services,
    required this._drain,
  });

  final EngineState _state;
  final SearchServices _services;
  final EngineDrain _drain;

  /// `SearchEngine.rebuild`.
  Future<IndexStats> rebuild({Set<String>? kinds}) async {
    await _services.backfill.rebuild(
      userId: _state.requireUser('rebuild()'),
      kinds: kinds,
    );
    return _drain.run();
  }

  /// `SearchEngine.pause`.
  void pause() {
    _state.checkNotDisposed();
    _state.pause.pause();
  }

  /// `SearchEngine.resume`.
  void resume() {
    _state.checkNotDisposed();
    if (_state.pause.resume()) _drain.wakeUps.afterWrite();
  }

  /// `SearchEngine.withoutIndexing`.
  Future<T> withoutIndexing<T>(Future<T> Function() body) async {
    pause();
    try {
      return await body();
    } finally {
      resume();
    }
  }

  /// `SearchEngine.optimize`.
  Future<void> optimize({Set<String>? kinds}) =>
      _services.transport.optimize(kinds ?? _requireKinds());

  /// `SearchEngine.verify`: SQLite's check, and the kinds `simulateDamage`
  /// made look damaged — whose simulation ends here.
  Future<Set<String>> verify({Set<String>? kinds}) async {
    final wanted = kinds ?? _requireKinds();
    final userId = _state.requireUser('verify()');
    final broken = {
      ...await _services.transport.verify(wanted, userId: userId),
      ..._state.takeSimulatedDamage(userId, wanted),
    };
    if (broken.isNotEmpty) await rebuild(kinds: broken);
    return broken;
  }

  /// `SearchEngine.getStuckDocuments`.
  Future<List<StuckDocument>> getStuckDocuments({Set<String>? kinds}) =>
      _services.stuck.getStuck(
        userId: _state.requireUser('getStuckDocuments()'),
        kinds: kinds,
      );

  /// `SearchEngine.retryStuckDocuments`.
  Future<void> retryStuckDocuments({Set<String>? kinds}) async {
    await _services.stuck.retry(
      userId: _state.requireUser('retryStuckDocuments()'),
      kinds: kinds,
    );
    _drain.wakeUps.afterWrite();
  }

  /// `SearchEngine.dropStuckDocuments`.
  Future<void> dropStuckDocuments({Set<String>? kinds}) => _services.stuck.drop(
    userId: _state.requireUser('dropStuckDocuments()'),
    kinds: kinds,
  );

  /// The registered kinds, with the disposed check every entry point does.
  Iterable<String> _requireKinds() {
    _state.checkNotDisposed();
    return _services.bindings.keys;
  }
}
