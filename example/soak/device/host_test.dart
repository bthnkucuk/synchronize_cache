/// A soak device's process: `fvm flutter test --enable-vmservice
/// device/host_test.dart`, started by the CLI (`fvm dart run soak`) with the
/// device's configuration in `SOAK_DEVICE`. Not a test of anything — the
/// way to run a device with the real wake listener, which needs Flutter's
/// binding (`SocketWakeListener` follows the app's lifecycle). Outside
/// `test/`, so `flutter test` never runs it by itself.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soak/soak_device.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';

void main() {
  // The wake listener reads the app's lifecycle through the binding.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('soak device', () async {
    // Real sockets: the test binding answers every HTTP request with 400.
    HttpOverrides.global = null;
    final source = Platform.environment[DeviceConfig.environmentKey];
    if (source == null) {
      markTestSkipped('No ${DeviceConfig.environmentKey}: run it from the CLI');
      return;
    }
    final config = DeviceConfig.decode(source);
    await SoakDevice(config: config, feedFactory: _feed).run();
  }, timeout: Timeout.none);
}

/// The live feed of a device: `SocketWakeListener` on the backend's `/ws`
/// (`--feed ws`) or socket.io feed (`--feed socketio`), as the demo app
/// builds it — the listener syncs the woken kind on the engine, catches up
/// on every connect, and renews the sign-in when the server refuses it.
SoakFeed _feed(FeedContext context) => _ListenerFeed(context);

final class _ListenerFeed implements SoakFeed {
  new(this._context);

  final FeedContext _context;
  late final WakeChannel _channel;
  late final SocketWakeListener<DeviceDatabase> _listener;
  StreamSubscription<WakeChannelEvent>? _events;
  String? _handedOut;

  final _counts = <String, int>{};

  void _count(String key) => _counts[key] = (_counts[key] ?? 0) + 1;

  @override
  Future<void> start() async {
    final base = Uri.parse(_context.config.backendUrl);
    _channel = switch (_context.config.feed) {
      'socketio' => SocketIoWakeChannel(
        urlProvider: () async => base.toString(),
        pathProvider: () async => '/socket_io',
        authProvider: () async {
          final token = _handedOut = await _context.token();
          return {'token': token};
        },
      ),
      _ => WebSocketWakeChannel(
        url: base.replace(
          scheme: base.scheme == 'https' ? 'wss' : 'ws',
          path: '/ws',
        ),
        parse: _readFrame,
        authProvider: () async {
          final token = _handedOut = await _context.token();
          return WebSocketAuth(query: {'token': token});
        },
        pingInterval: const Duration(seconds: 20),
      ),
    };
    _events = _channel.events.listen((event) {
      switch (event) {
        case WakeChannelConnected():
          _count('connected');
        case WakeReceived():
          _count('wakes');
        case WakeChannelDisconnected(:final refused, :final retrying):
          _count(refused ? 'refused' : 'disconnected');
          if (retrying) _count('retryingByItself');
        case WakeChannelError():
          _count('errors');
      }
    });
    _listener = SocketWakeListener<DeviceDatabase>.channel(
      channel: _channel,
      engine: _context.engine,
      reconnectionDelay: const Duration(seconds: 1),
      reconnectionDelayMax: const Duration(seconds: 30),
      onRefused: (_) async {
        _count('renewed');
        await _context.renewToken(rejected: _handedOut);
      },
      onError: (error, _, [_]) =>
          _context.onError(error.runtimeType.toString()),
    );
    await _listener.start();
  }

  static WakeMessage? _readFrame(Object? message) {
    if (message is! String) return null;
    final frame = jsonDecode(message);
    if (frame is! Map<String, Object?>) return null;
    final kind = frame['kind'];
    return frame['type'] == 'changed' && kind is String
        ? WakeMessage(
            kind,
            id: frame['id'] as String?,
            device: frame['device'] as String?,
          )
        : null;
  }

  @override
  Future<void> stop() async {
    await _listener.dispose();
    await _events?.cancel();
    final channel = _channel;
    if (channel is WebSocketWakeChannel) await channel.dispose();
  }

  @override
  Map<String, Object?> stats() => {
    ..._counts,
    'state': _listener.status.value.state.name,
  };
}
