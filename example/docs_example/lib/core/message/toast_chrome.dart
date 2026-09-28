import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter/widgets.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Where toasts appear, and the one place that shows every sent [Message]:
/// ire's `ToastChrome`, in `MaterialApp.router`'s `builder`.
///
/// The design's [AppToastLayer] draws the toasts over the navigator. Under
/// it, the [MessageSink] is followed by a state container its provider owns
/// and closes: every send is a state of its own — the same message sent
/// twice shows twice.
final class const ToastChrome({super.key, required final Widget child})
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => AppToastLayer(
    child: BlocSignalProvider<StreamBlocSignal<_Sent?>>(
      create: (_) => StreamBlocSignal(
        MessageSink.stream.map(_Sent.new),
        initialState: null,
        options: const SignalOptions(name: 'SentMessages'),
      ),
      lazy: false,
      child: BlocSignalListener<StreamBlocSignal<_Sent?>, _Sent?>(
        listener: (context, sent) => sent?.message.showToast(context),
        child: child,
      ),
    ),
  );
}

/// One send of a [message]: equal only to itself.
final class _Sent {
  new(this.message);

  final Message message;
}
