import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:flutter/foundation.dart' show Listenable, immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The demo window's own channel for what a user is told: a sheet or a
/// dialog over the window that finishes its work after it closed — a
/// delete confirmed, a conflict settled — [send]s its message here, the way
/// a cubit elsewhere sends to the app's `MessageSink`, and the window shows
/// it among its own toasts.
abstract final class DemoMessages {
  static final StreamController<Message> _controller =
      StreamController<Message>.broadcast(sync: true);

  /// Tells the window's reader [message].
  static void send(Message message) => _controller.add(message);

  /// Every message sent, in order.
  static Stream<Message> get stream => _controller.stream;
}

/// The messages for the window to show, now: equal only to itself, so the
/// same message twice shows twice.
@immutable
final class DemoToasts {
  const new(this.messages);

  final List<Message> messages;
}

/// What the demo window shows as toasts, when it can be seen.
///
/// Two sources: the window's channel ([DemoMessages]) and the message a run
/// of the sync somebody asked for leaves in the session's
/// [SyncServiceState] — taken, then cleared, so it shows once. The window's
/// toasts appear over its body, which a sheet over the window covers: a
/// message that comes while one is open waits for the window to be on top
/// again ([windowOnTop], followed through [demoPath]) and shows then.
final class DemoToastsCubit extends CubitSignal<DemoToasts?> {
  new({
    required this._sync,
    required this._demoPath,
    required this._windowOnTop,
  }) : super(
         initialState: null,
         options: const SignalOptions(name: 'DemoToastsCubit'),
       ) {
    _sent = DemoMessages.stream.listen(_queueAndRelease);
    _stopSync = _sync.state.subscribe((state) {
      final message = state.message;
      if (message == null) return;
      _sync.clearMessage();
      _queueAndRelease(message);
    });
    _demoPath.addListener(_release);
  }

  final SyncService _sync;
  final Listenable _demoPath;
  final bool Function() _windowOnTop;
  final List<Message> _waiting = [];
  late final StreamSubscription<Message> _sent;
  late final void Function() _stopSync;

  void _queueAndRelease(Message message) {
    _waiting.add(message);
    _release();
  }

  void _release() {
    if (isClosed || _waiting.isEmpty || !_windowOnTop()) return;
    final ready = List<Message>.unmodifiable(_waiting);
    _waiting.clear();
    emit(DemoToasts(ready));
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _demoPath.removeListener(_release);
    _stopSync();
    unawaited(_sent.cancel());
    await super.close();
  }
}
