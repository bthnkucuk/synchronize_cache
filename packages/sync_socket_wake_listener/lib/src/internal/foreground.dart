import 'dart:ui' show AppLifecycleState;

/// Whether the app is on screen in [state].
///
/// `inactive` is: a glance at Control Center, the app switcher, a system
/// dialog or an incoming call leave the app visible, and must not cost a
/// reconnect or a sync each time. `null` — nothing reported yet — is too: an
/// app that has not been told otherwise is starting in the foreground.
bool isForeground(AppLifecycleState? state) => switch (state) {
  null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
  AppLifecycleState.hidden ||
  AppLifecycleState.paused ||
  AppLifecycleState.detached => false,
};
