import 'package:http/http.dart' as http;
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/options.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// What the server's `POST /batch` does for the run's kind.
enum BatchSupport {
  /// Answers every operation of the kind on its own.
  served,

  /// There is no batch endpoint (`404`, `405`, `501`).
  noEndpoint,

  /// The endpoint answers, but every operation of the kind with `404`: it
  /// does not take this kind.
  kindNotServed,

  /// The endpoint answers in a way the client cannot read.
  unreadable,
}

/// What a check works with: the run's options, its HTTP, its records, and
/// what earlier checks found out about the server.
final class CheckContext {
  CheckContext({
    required this.options,
    required this.wire,
    required this.fixtures,
    required this.client,
  });

  final ConformanceOptions options;
  final Wire wire;
  final Fixtures fixtures;

  /// The HTTP client of the run, for the real client's transport.
  final http.Client client;

  /// The settings the server needs of its apps, found by the checks: "set
  /// RestTransport(batchSize:) to 50 at most".
  final List<String> advice = [];

  /// The exchange [batchSupport] was decided by.
  Exchange? batchProbe;
  Future<BatchSupport>? _batchSupport;

  /// What `POST /batch` does for the kind — probed once, with one upsert of
  /// a new record, by the first check that needs to know.
  Future<BatchSupport> batchSupport() => _batchSupport ??= _probeBatch();

  Future<BatchSupport> _probeBatch() async {
    final id = fixtures.newId('batch-probe');
    final exchange = batchProbe = await wire.batch([
      {
        'opId': fixtures.key(),
        'kind': options.kind,
        'id': id,
        'type': 'upsert',
        'payload': {'id': id, ...fixtures.body()},
      },
    ]);
    final results = exchange.object?['results'];
    if (!exchange.ok) {
      return const {404, 405, 501}.contains(exchange.status) && results == null
          ? BatchSupport.noEndpoint
          : BatchSupport.unreadable;
    }
    if (results is! List || results.length != 1) {
      return BatchSupport.unreadable;
    }
    final result = results.single;
    if (result is! Map || result['statusCode'] is! int) {
      return BatchSupport.unreadable;
    }
    return result['statusCode'] == 404
        ? BatchSupport.kindNotServed
        : BatchSupport.served;
  }

  /// Why the batch checks cannot be made, or null when they can.
  Future<String?> batchSkipReason() async => switch (await batchSupport()) {
    BatchSupport.served => null,
    BatchSupport.noEndpoint =>
      'The server has no POST /batch (${batchProbe!.statusLine}): an app '
          'keeps RestTransport(enableBatch: false), the default.',
    BatchSupport.kindNotServed =>
      'POST /batch answers an operation of "${options.kind}" with 404: the '
          'server does not batch this kind, so an engine with '
          'RestTransport(enableBatch: true) must not sync it.',
    BatchSupport.unreadable =>
      'POST /batch answered in a way the client cannot read (see '
          'batch.envelope): ${batchProbe!.statusLine}',
  };

  /// Remembers a setting the server needs of its apps.
  void advise(String setting) {
    if (!advice.contains(setting)) advice.add(setting);
  }
}
