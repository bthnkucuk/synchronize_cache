import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/logs/model/logs_query.dart';
import 'package:flutter/foundation.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the log's chips offer: the levels and the types there are, each
/// with how many lines it has.
@immutable
final class LogFacets {
  const new({this.scopes = const [], this.counts = const {}});

  /// The scopes the search index has — `level/type` — from the engine's
  /// `watchScopesOf`: what a search can be narrowed to.
  final List<String> scopes;

  /// How many lines of each scope the log keeps.
  final Map<String, int> counts;

  Iterable<String> get _all => {...scopes, ...counts.keys};

  /// The levels there are, most severe first.
  List<String> get levels {
    final present = {for (final scope in _all) scopeParts(scope).$1};
    return [
      for (final level in logLevels)
        if (present.remove(level.name)) level.name,
      ...present.toList()..sort(),
    ];
  }

  /// The types there are, in alphabetical order.
  List<String> get types =>
      {for (final scope in _all) scopeParts(scope).$2}.toList()..sort();

  /// Lines of [level].
  int countOfLevel(String level) =>
      _sum((scope) => scopeParts(scope).$1 == level);

  /// Lines of [type].
  int countOfType(String type) => _sum((scope) => scopeParts(scope).$2 == type);

  /// Every line the log keeps.
  int get total => _sum((_) => true);

  int _sum(bool Function(String scope) test) => counts.entries
      .where((entry) => test(entry.key))
      .fold(0, (sum, entry) => sum + entry.value);

  @override
  bool operator ==(Object other) =>
      other is LogFacets &&
      listEquals(other.scopes, scopes) &&
      mapEquals(other.counts, counts);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(scopes),
    Object.hashAllUnordered(counts.entries.map((e) => (e.key, e.value))),
  );
}

/// The log's chips, live: the scopes from the search index
/// (`watchScopesOf('logs')`) and the counts from the table — both follow
/// every line as it is written, whether or not the list is paused.
final class LogFacetsCubit extends CubitSignal<LogFacets> {
  new({required LogStore store, required SearchEngine<DeviceDatabase> engine})
    : super(
        initialState: const LogFacets(),
        options: const SignalOptions(name: 'LogFacetsCubit'),
      ) {
    _scopes = engine
        .watchScopesOf(LogStore.kind)
        .listen((scopes) => _emit(scopes: scopes), onError: _failed);
    _counts = store.watchScopeCounts().listen(
      (counts) => _emit(counts: counts),
      onError: _failed,
    );
  }

  late final StreamSubscription<List<String>> _scopes;
  late final StreamSubscription<Map<String, int>> _counts;

  void _emit({List<String>? scopes, Map<String, int>? counts}) {
    if (isClosed) return;
    emit(
      LogFacets(scopes: scopes ?? value.scopes, counts: counts ?? value.counts),
    );
  }

  void _failed(Object error, StackTrace stackTrace) {
    if (!isClosed) emitError(error, stackTrace);
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    await _scopes.cancel();
    await _counts.cancel();
    await super.close();
  }
}
