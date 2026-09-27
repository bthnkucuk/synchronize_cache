import 'package:docs_example/features/sync/cubit/network_switch.dart';
import 'package:http/http.dart' as http;

/// An [http.Client] that fails every request while [network] is off.
///
/// It throws an `http.ClientException`, which is what a browser and dart:io
/// raise when a host cannot be reached — so the sync engine takes it for the
/// environment's fault and does **not** count the attempt against the
/// operation.
final class SwitchableClient extends http.BaseClient {
  /// Requests go through [inner] while the network is on; without one, a
  /// client of its own, which [close] closes.
  new(this.network, {http.Client? inner})
    : _inner = inner ?? http.Client(),
      _ownsInner = inner == null;

  final NetworkSwitch network;
  final http.Client _inner;
  final bool _ownsInner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!network.online) {
      throw http.ClientException(
        'No connection (switched off in the Sync lab)',
        request.url,
      );
    }
    return _inner.send(request);
  }

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
