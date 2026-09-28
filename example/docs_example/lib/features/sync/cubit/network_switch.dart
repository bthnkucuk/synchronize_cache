import 'package:bloc_signals/bloc_signals.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Makes this device behave as if it had no network — the Sync lab's
/// airplane mode.
///
/// Turning the backend off would not do: that is a *server* outage (503),
/// and the point of the experiment is that a dead network and a dead server
/// look different to the user and the same to the retry budget — neither
/// counts against the item.
///
/// One per device (`SessionEnvironment.network`), so it stays as it is when
/// another user signs in, and everything the device sends goes through it:
/// the sync, the live feed's socket, the sign-ins and the attachment
/// downloads (`SwitchableClient`). Its state is whether requests may leave
/// the device.
final class NetworkSwitch extends CubitSignal<bool> {
  new()
    : super(
        initialState: true,
        options: const SignalOptions(name: 'NetworkSwitch'),
      );

  /// Whether requests may leave this device.
  bool get online => value;

  set online(bool value) {
    if (!isClosed) emit(value);
  }
}
