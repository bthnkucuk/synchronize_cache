import 'dart:async';

import 'package:docs_example/core/message/message.dart';

/// The one channel every sent [Message] goes through: a cubit [add]s a
/// message — or calls [MessageSend.send] on it — the way it would `throw`,
/// and `ToastChrome`, over every screen, shows it. ire's toastz channel.
///
/// Delivery is synchronous: [add] returns after every listener ran. A
/// broadcast stream drops what nobody listens to, so a message sent before
/// the app shows anything is lost.
abstract final class MessageSink {
  static final StreamController<Message> _controller =
      StreamController<Message>.broadcast(sync: true);

  /// Sends [message] to every listener.
  static void add(Message message) => _controller.add(message);

  /// Every message sent, in order.
  static Stream<Message> get stream => _controller.stream;
}

/// `SyncedMessage(stats).send()` reads like `throw`.
extension MessageSend on Message {
  void send() => MessageSink.add(this);
}
