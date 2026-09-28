import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:flutter/foundation.dart';

/// Puts every cubit's creation, failure and closing into the log — what
/// ire's `TalkerBlocObserver` does for `package:bloc`, for bloc_signals.
///
/// A cubit is named by the name its state was given —
/// `options: SignalOptions(name: 'LogsCubit')` in its constructor, which
/// bloc_signals gives its state signal. The name is a string literal, and a
/// release build keeps it as it is; a type's name it does not: the web's
/// release build minifies `LoadCubit<LogEntry?>` into `minified:hX<…?>`. So
/// a cubit without a name of its own is logged by its type only in a debug
/// build ([debug]), and as "An unnamed state container" in any other.
///
/// State changes are not logged here: a search field emits on every
/// keystroke, and the services already log what those changes are about.
final class TalkerBlocSignalObserver extends BlocSignalObserver {
  const new(this.talker, {this.debug = kDebugMode});

  final Talker talker;

  /// Whether types keep their names — a debug build.
  final bool debug;

  /// What the log calls [bloc]: its own name, or — in a debug build — its
  /// type.
  String nameOf(BlocSignalBase<dynamic> bloc) =>
      stateNameOf(bloc) ??
      (debug ? '${bloc.runtimeType}' : 'An unnamed state container');

  @override
  void onCreate(BlocSignalBase<dynamic> bloc) => writeLog(
    talker,
    LogTopic.state,
    '${nameOf(bloc)} created',
    level: LogLevel.debug,
  );

  @override
  void onError(
    BlocSignalBase<dynamic> bloc,
    Object error,
    StackTrace stackTrace,
  ) => writeLog(
    talker,
    LogTopic.state,
    '${nameOf(bloc)} failed',
    level: LogLevel.error,
    error: error,
    stackTrace: stackTrace,
  );

  @override
  void onClose(BlocSignalBase<dynamic> bloc) => writeLog(
    talker,
    LogTopic.state,
    '${nameOf(bloc)} closed',
    level: LogLevel.debug,
  );
}

/// The name [bloc]'s state was given (`SignalOptions(name:)`), or null when
/// it has only bloc_signals' default — its type's name and `.state`, which
/// a release build minifies.
String? stateNameOf(BlocSignalBase<dynamic> bloc) {
  final name = bloc.state.name;
  if (name == null || name == '${bloc.runtimeType}.state') return null;
  return name;
}
