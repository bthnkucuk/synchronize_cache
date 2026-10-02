import 'dart:developer' as developer;
import 'dart:isolate' as isolate;

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

/// Instances alive on the device's heap after a full collection, of the
/// classes whose number must not grow with time — read from the process's
/// own VM service (a device runs with `flutter test --enable-vmservice`).
///
/// A timer, a stream subscription, an engine, a socket or an HTTP
/// connection that is left behind by every sync or every reconnect shows up
/// here as a count that climbs; one that is let go stays flat.
final class HeapCensus {
  new _(this._service, this._isolateId);

  final VmService _service;
  final String _isolateId;

  /// The classes counted. Exact names, as the VM reports them.
  static const watched = {
    '_Timer',
    '_BroadcastSubscription',
    '_ControllerSubscription',
    '_ForwardingStreamSubscription',
    '_SinkTransformerStreamSubscription',
    '_BufferingStreamSubscription',
    '_BroadcastStreamController',
    '_AsyncBroadcastStreamController',
    '_SyncBroadcastStreamController',
    '_AsyncStreamController',
    '_SyncStreamController',
    '_Completer',
    '_AsyncCompleter',
    'SyncEngine',
    'RestTransport',
    'SocketWakeListener',
    'WebSocketWakeChannel',
    'IOWebSocketChannel',
    '_WebSocketImpl',
    '_HttpClientConnection',
    '_HttpClient',
    '_RawSocket',
    'StreamQueryStore',
    'QueryStream',
    'OutboxEntry',
    'UpsertOp',
    'DeleteOp',
  };

  /// The census of this process, or null when it has no VM service.
  static Future<HeapCensus?> open() async {
    final info = await developer.Service.getInfo();
    final uri = info.serverWebSocketUri;
    if (uri == null) return null;
    final isolateId = developer.Service.getIsolateId(isolate.Isolate.current);
    if (isolateId == null) return null;
    final service = await vmServiceConnectUri(uri.toString());
    return HeapCensus._(service, isolateId);
  }

  /// Collects garbage, then counts [watched] and reads the heap's size.
  Future<Map<String, Object?>> take() async {
    final profile = await _service.getAllocationProfile(_isolateId, gc: true);
    final counts = <String, int>{};
    for (final member in profile.members ?? const <ClassHeapStats>[]) {
      final name = member.classRef?.name;
      if (name == null || !watched.contains(name)) continue;
      counts[name] = (counts[name] ?? 0) + (member.instancesCurrent ?? 0);
    }
    final usage = profile.memoryUsage;
    return {
      'heapUsed': usage?.heapUsage,
      'heapCapacity': usage?.heapCapacity,
      'external': usage?.externalUsage,
      'instances': counts,
    };
  }

  Future<void> close() => _service.dispose();
}
