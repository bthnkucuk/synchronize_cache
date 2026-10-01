import 'dart:ui' show AppLifecycleState;

import 'package:flutter/widgets.dart' show WidgetsBinding;

/// How long [whileAway] keeps the app off screen after what was done
/// meanwhile: a moment.
const awayFor = Duration(milliseconds: 500);

/// Takes the app off screen through the binding — inactive, hidden, as the
/// framework reports a browser tab that was hidden — does [meanwhile], and
/// a moment ([awayFor]) later brings it back: inactive, resumed — also when
/// [meanwhile] failed.
///
/// What a real tab switch does, through the same door: every
/// `WidgetsBindingObserver` hears it — each session's
/// `AppLifecycleSyncHandler`, each live feed's listener — and the frames
/// stop while the app is away, as they do in a hidden tab. Case L4 and its
/// scenario.
Future<T> whileAway<T>(Future<T> Function() meanwhile) async {
  _step(const [AppLifecycleState.inactive, AppLifecycleState.hidden]);
  try {
    final result = await meanwhile();
    await Future<void>.delayed(awayFor);
    return result;
  } finally {
    _step(const [AppLifecycleState.inactive, AppLifecycleState.resumed]);
  }
}

/// A glance away — the window unfocused, and back — through the binding:
/// inactive, then resumed. The app stays on screen: it costs no sync.
Future<void> glanceAway() async {
  _step(const [AppLifecycleState.inactive]);
  await Future<void>.delayed(awayFor);
  _step(const [AppLifecycleState.resumed]);
}

void _step(List<AppLifecycleState> states) {
  final binding = WidgetsBinding.instance;
  for (final state in states) {
    binding.handleAppLifecycleStateChanged(state);
  }
}
