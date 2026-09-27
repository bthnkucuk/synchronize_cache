import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';

/// Puts every cubit's creation, failure and closing into the log — what
/// ire's `TalkerBlocObserver` does for `package:bloc`, for bloc_signals.
///
/// State changes are not logged here: a search field emits on every
/// keystroke, and the services already log what those changes are about.
final class TalkerBlocSignalObserver extends BlocSignalObserver {
  const new(this.talker);

  final Talker talker;

  @override
  void onCreate(BlocSignalBase<dynamic> bloc) => writeLog(
    talker,
    LogTopic.state,
    '${bloc.runtimeType} created',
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
    '${bloc.runtimeType} failed',
    level: LogLevel.error,
    error: error,
    stackTrace: stackTrace,
  );

  @override
  void onClose(BlocSignalBase<dynamic> bloc) => writeLog(
    talker,
    LogTopic.state,
    '${bloc.runtimeType} closed',
    level: LogLevel.debug,
  );
}
