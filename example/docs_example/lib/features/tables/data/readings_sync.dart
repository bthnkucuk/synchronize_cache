import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';

/// Sends the readings: many small rows, written once — the kind that shows
/// what the transport does with them.
///
/// **Batch push** is a transport setting (`RestTransport(enableBatch:)`)
/// and an engine has one transport, so the readings have an engine of
/// their own: made for a send, over the session's database, with
/// `RestTransport(enableBatch: true, pushConcurrency:, batchSize:)` — its
/// queued readings go out as `POST /batch` requests of [batchSize]
/// operations, [pushConcurrency] of them at a time, and every operation
/// gets its own answer, so a refused reading is refused alone. The session's
/// engine does not know the kind (`FeatureKinds.session`), and an engine
/// sends only the kinds of its own tables — its pushes, its full resync and
/// its push after a write leave the readings alone — so it never sends them
/// one by one.
///
/// **`Retry-After`**: a `429` or a `5xx` that says how long to wait is
/// retried after that long — at least [backoffMin] — not after the
/// transport's own backoff. A wait longer than [backoffMax] fails the send
/// at once, carrying it (`TransportException.retryAfter`). While a batch
/// waits, [wire] says until when, and for which readings.
///
/// **Only sends.** A pull could run into the engine's full-resync gate,
/// whose markers are the database's, not this engine's: a resync of this
/// one kind would stand for the whole database. Another device's readings
/// arrive when the backend's socket.io feed says so (case L6): the session's
/// sync pulls them with an engine of their own, once no full resync is due
/// (`SyncService.socketIoKinds`).
///
/// Every engine on the database listens to what is queued
/// (`SyncDatabaseMixin.addOutboxCommittedListener`) and follows its own
/// kinds, so this one, made for a send and disposed after it, takes nothing
/// from the session's engine — its push after a write goes on as it was.
final class ReadingsSync {
  /// [token] and [refreshToken] are the session's (`UserCredentials`);
  /// [client] is what the requests go through, underneath the tap that
  /// measures them — the session's, with the device's network switch;
  /// [device] is said on every request (`X-Device-Id`).
  new({
    required this._db,
    required this.backendUrl,
    required this.token,
    this.refreshToken,
    this.client,
    this.device,
    this.batchSize = 25,
    this.pushConcurrency = 2,
    this.maxRetries = 2,
    this.backoffMin = const Duration(milliseconds: 250),
    this.backoffMax = const Duration(seconds: 5),
    this.requestTimeout = const Duration(seconds: 15),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final AppDatabase _db;
  final Uri backendUrl;
  final AuthTokenProvider token;
  final AuthTokenProvider? refreshToken;
  final http.Client? client;
  final String? device;

  /// Operations per `POST /batch`.
  final int batchSize;

  /// Batch requests in flight at once.
  final int pushConcurrency;

  /// Attempts of a request after its first, `429`s and `503`s included.
  final int maxRetries;

  /// The transport's own backoff between attempts, and the bounds of a
  /// `Retry-After`.
  final Duration backoffMin;
  final Duration backoffMax;
  final Duration requestTimeout;
  final DateTime Function() _now;

  /// Where the send under way stands — for the readings' chips.
  final ValueNotifier<ReadingsWire> wire = ValueNotifier(const ReadingsWire());

  Future<ReadingsSend>? _sending;
  bool _disposed = false;

  /// Sends every queued reading, and says what it took. A send while one
  /// is under way joins it.
  Future<ReadingsSend> send() =>
      _sending ??= _send().whenComplete(() => _sending = null);

  Future<ReadingsSend> _send() async {
    const kind = FeatureKinds.readings;
    final before = {
      for (final entry in await _db.outbox.getEntries(kinds: const {kind}))
        entry.opId: entry.tryCount,
    };
    final tap = _Tap(client, device: device, now: _now, tell: _tell);
    final engine = SyncEngine<AppDatabase>(
      db: _db,
      transport: RestTransport(
        base: backendUrl,
        token: token,
        refreshToken: refreshToken,
        client: tap,
        enableBatch: true,
        batchSize: batchSize,
        pushConcurrency: pushConcurrency,
        maxRetries: maxRetries,
        backoffMin: backoffMin,
        backoffMax: backoffMax,
        requestTimeout: requestTimeout,
      ),
      tables: [readingSyncTable(_db)],
      // Written once: nothing to settle but a write that the server has
      // meanwhile — this device's version stands.
      config: const SyncConfig(
        pageSize: 100,
        conflictStrategy: ConflictStrategy.clientWins,
      ),
    );
    _tell(const ReadingsWire(sending: true));
    SyncRunResult? result;
    String? error;
    try {
      result = await engine.syncRun(
        pushKinds: const {kind},
        pullKinds: const {},
      );
      error = result.firstError?.message;
    } on Object catch (e) {
      error = '$e';
    } finally {
      engine.dispose();
      _tell(const ReadingsWire());
    }
    // What the server refused is what is still queued with one more
    // attempt counted — the outbox is where the engine keeps it. (Its
    // events come on a stream of their own, some after the run is over.)
    final rejected = {
      for (final entry in await _db.outbox.getEntries(kinds: const {kind}))
        if (entry.tryCount > (before[entry.opId] ?? 0))
          entry.entityId: entry.lastError ?? 'refused',
    };
    return ReadingsSend(
      queued: before.length,
      exchanges: tap.exchanges,
      maxInFlight: tap.maxInFlight,
      sent: result?.stats.pushed ?? 0,
      rejected: rejected,
      waits: tap.waits,
      error: error,
    );
  }

  /// [wire] says [now] — until [dispose].
  void _tell(ReadingsWire now) {
    if (!_disposed) wire.value = now;
  }

  /// The send under way, when there is one: what closing waits for.
  Future<void> get idle => _sending ?? Future.value();

  /// Stops telling [wire]; a send under way finishes by itself.
  void dispose() {
    _disposed = true;
    wire.dispose();
  }
}

/// Where a send of the readings stands.
@immutable
final class ReadingsWire {
  const new({this.sending = false, this.waitingUntil, this.waiting = const {}});

  /// Whether a send is under way.
  final bool sending;

  /// Until when the server asked the batch of [waiting] to wait
  /// (`Retry-After`); `null` when nothing waits.
  final DateTime? waitingUntil;

  /// The readings of the batch that waits.
  final Set<String> waiting;

  @override
  bool operator ==(Object other) =>
      other is ReadingsWire &&
      other.sending == sending &&
      other.waitingUntil == waitingUntil &&
      setEquals(other.waiting, waiting);

  @override
  int get hashCode =>
      Object.hash(sending, waitingUntil, Object.hashAllUnordered(waiting));
}

/// One request of a send, as the tap saw it.
@immutable
final class ReadingsExchange {
  const new({
    required this.method,
    required this.path,
    required this.started,
    this.ended,
    this.status,
    this.retryAfter,
    this.ids = const [],
  });

  final String method;
  final String path;
  final DateTime started;
  final DateTime? ended;

  /// `null` when no answer came.
  final int? status;

  /// What the answer's `Retry-After` asked for.
  final Duration? retryAfter;

  /// The readings it carried.
  final List<String> ids;

  bool get isBatch => path.endsWith('/batch');

  ReadingsExchange ended_({
    required DateTime at,
    int? status,
    Duration? retryAfter,
  }) => ReadingsExchange(
    method: method,
    path: path,
    started: started,
    ended: at,
    status: status,
    retryAfter: retryAfter,
    ids: ids,
  );

  @override
  String toString() =>
      '$method $path ${status ?? '—'} (${ids.length} op${ids.length == 1 ? '' : 's'})';
}

/// What a send of the readings did.
@immutable
final class ReadingsSend {
  const new({
    required this.queued,
    required this.exchanges,
    required this.maxInFlight,
    required this.sent,
    required this.rejected,
    required this.waits,
    this.error,
  });

  /// Readings queued when it started.
  final int queued;

  /// Every request, in the order they were sent.
  final List<ReadingsExchange> exchanges;

  /// The most requests that were in flight at once.
  final int maxInFlight;

  /// Readings the server took.
  final int sent;

  /// Readings the server refused, by id, with why.
  final Map<String, String> rejected;

  /// How long each batch that was told to wait (`Retry-After`) waited
  /// before it was sent again.
  final List<Duration> waits;

  /// Why the send failed, when it did.
  final String? error;

  int get requests => exchanges.length;

  int get batchRequests => exchanges.where((e) => e.isBatch).length;

  /// `1 request (25 ops) · 2 at a time`, and what was refused.
  String get summary {
    final ops = exchanges.fold<int>(0, (sum, e) => sum + e.ids.length);
    final throttled = exchanges.where((e) => e.status == 429).length;
    return [
      '$queued queued',
      '$requests request${requests == 1 ? '' : 's'} carrying $ops '
          'operation${ops == 1 ? '' : 's'}',
      'at most $maxInFlight at a time',
      '$sent sent',
      '${rejected.length} refused',
      if (throttled > 0)
        '$throttled answered 429, waited '
            '${[for (final wait in waits) '${(wait.inMilliseconds / 1000).toStringAsFixed(2)} s'].join(', ')}',
    ].join(' · ');
  }
}

/// The readings' client: says which device a request comes from, and
/// measures every request — what it carried, how many were in flight at
/// once, and what a `Retry-After` made a batch wait.
final class _Tap extends http.BaseClient {
  new(
    http.Client? inner, {
    required this.device,
    required this.now,
    required this.tell,
  }) : _inner = inner ?? http.Client(),
       _ownsInner = inner == null;

  final http.Client _inner;
  final bool _ownsInner;
  final String? device;
  final DateTime Function() now;

  /// Says where the send stands ([ReadingsSync.wire]).
  final void Function(ReadingsWire now) tell;

  final List<ReadingsExchange> exchanges = [];
  final List<Duration> waits = [];
  int maxInFlight = 0;
  int _inFlight = 0;

  /// The readings told to wait, and when they were told.
  ({Set<String> ids, DateTime at})? _told;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final device = this.device;
    if (device != null) request.headers['X-Device-Id'] = device;
    final ids = _idsOf(request);
    final started = now();
    final told = _told;
    if (told != null && ids.any(told.ids.contains)) {
      waits.add(started.difference(told.at));
      _told = null;
      tell(const ReadingsWire(sending: true));
    }
    final index = exchanges.length;
    exchanges.add(
      ReadingsExchange(
        method: request.method,
        path: request.url.path,
        started: started,
        ids: ids,
      ),
    );
    _inFlight++;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    try {
      final response = await _inner.send(request);
      final retryAfter = _retryAfterOf(response.headers['retry-after']);
      final at = now();
      exchanges[index] = exchanges[index].ended_(
        at: at,
        status: response.statusCode,
        retryAfter: retryAfter,
      );
      if (retryAfter != null &&
          (response.statusCode == 429 || response.statusCode == 503)) {
        _told = (ids: {...ids}, at: at);
        tell(
          ReadingsWire(
            sending: true,
            waitingUntil: at.add(retryAfter),
            waiting: {...ids},
          ),
        );
      }
      return response;
    } on Object {
      exchanges[index] = exchanges[index].ended_(at: now());
      rethrow;
    } finally {
      _inFlight--;
    }
  }

  static Duration? _retryAfterOf(String? value) {
    final seconds = int.tryParse(value ?? '');
    return seconds == null ? null : Duration(seconds: seconds);
  }

  /// The readings [request] carries: the operations of a `POST /batch`,
  /// the id of a `PUT /readings/{id}`.
  static List<String> _idsOf(http.BaseRequest request) {
    final segments = request.url.pathSegments;
    if (request is http.Request && segments.isNotEmpty) {
      if (segments.last == 'batch') {
        try {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return [
            for (final op in (body['ops'] as List? ?? const []))
              if (op is Map && op['id'] is String) op['id'] as String,
          ];
        } on Object {
          return const [];
        }
      }
      if (segments.length == 2) return [Uri.decodeComponent(segments[1])];
    }
    return const [];
  }

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
