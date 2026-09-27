import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/talker_bloc_signal_observer.dart';
import 'package:talker_flutter/talker_flutter.dart';

/// The app's log, set up the way ire's `setupTalker` does it: one [Talker],
/// and every state container's lifecycle written to it.
///
/// [console] off keeps a test quiet; the history is kept either way.
Talker setupTalker({bool console = true}) {
  final talker = TalkerFlutter.init(
    settings: TalkerSettings(maxHistoryItems: 2000, useConsoleLogs: console),
  );
  // One slot, assigned rather than added — ire's
  // `Bloc.observer = TalkerBlocObserver(...)` — so a second call replaces
  // the observer instead of logging every line twice.
  BlocSignalObserver.observer = TalkerBlocSignalObserver(talker);
  return talker;
}
