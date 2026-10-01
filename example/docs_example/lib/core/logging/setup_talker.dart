import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/talker_bloc_signal_observer.dart';
import 'package:flutter/foundation.dart';
import 'package:talker/talker.dart';

/// The app's log, set up the way ire's `setupTalker` does it: one [Talker],
/// and every state container's lifecycle written to it.
///
/// [observer] gets every line — the log's store (`LogStoreObserver`), which
/// keeps them for `/logs`. [console] off keeps a test quiet. Talker keeps no
/// history of its own: the store is the history.
Talker setupTalker({bool console = true, TalkerObserver? observer}) {
  final talker = Talker(
    // A browser's console by talker's own output, in colour; elsewhere
    // Flutter's throttled `debugPrint`, which a device's log does not
    // truncate — one plain line an entry: iOS's log escapes the colours
    // (`\^[[38;5;255m`), and the box around an entry was two lines more.
    logger: kIsWeb
        ? TalkerLogger()
        : TalkerLogger(
            output: debugPrint,
            settings: TalkerLoggerSettings(enableColors: false),
            formatter: const _PlainLines(),
          ),
    observer: observer,
    settings: TalkerSettings(useHistory: false, useConsoleLogs: console),
  );
  // One slot, assigned rather than added — ire's
  // `Bloc.observer = TalkerBlocObserver(...)` — so a second call replaces
  // the observer instead of logging every line twice.
  BlocSignalObserver.observer = TalkerBlocSignalObserver(talker);
  return talker;
}

/// An entry as it is — its own lines (an error's stack trace) and nothing
/// around them.
final class const _PlainLines() implements LoggerFormatter {
  @override
  String fmt(LogDetails details, TalkerLoggerSettings settings) =>
      '${details.message ?? ''}';
}
