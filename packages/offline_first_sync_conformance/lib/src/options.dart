import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// The live feed a run checks besides the REST contract (`--feed`).
enum FeedKind {
  /// No feed: the `feed` checks are skipped.
  none,

  /// A plain WebSocket, signed in with `?token=` — the demo backend's
  /// `GET /ws`.
  ws,

  /// socket.io (Engine.IO v4, the websocket transport), signed in with the
  /// CONNECT's auth payload `{"token": …}` — the demo backend's
  /// `/socket_io/`.
  socketio;

  /// Where the feed is unless `--feed-path` says otherwise: the demo
  /// backend's paths. A stock socket.io server listens on `/socket.io`.
  String get defaultPath => switch (this) {
    none => '',
    ws => '/ws',
    socketio => '/socket_io',
  };
}

/// A request of the server's own that makes its next write answer `429` or
/// `503` (`--throttle '<METHOD> <path> [json]'`) — the demo backend's
/// `POST /simulate/throttle {"requests": 1, "retryAfter": 1}`.
///
/// The one request a run makes outside the contract, and only when it is
/// named: without it the `retry-after` check is skipped.
@immutable
final class ThrottleHook {
  const ThrottleHook({required this.method, required this.path, this.body});

  /// Reads `POST /simulate/throttle {"requests":1}`: a method, a path below
  /// the base URL and, optionally, a JSON body.
  factory ThrottleHook.parse(String spec) {
    final match = RegExp(r'^\s*([A-Za-z]+)\s+(\S+)\s*(.*)$').firstMatch(spec);
    if (match == null) {
      throw FormatException(
        'Expected "<METHOD> <path> [json body]", e.g. '
        '"POST /simulate/throttle {\\"requests\\":1}"',
        spec,
      );
    }
    final rest = match[3]!.trim();
    if (rest.isNotEmpty) {
      // Refused here rather than sent: a body the server cannot read arms
      // nothing, and the check would only say that no 429 came.
      jsonDecode(rest);
    }
    return ThrottleHook(
      method: match[1]!.toUpperCase(),
      path: match[2]!,
      body: rest.isEmpty ? null : rest,
    );
  }

  final String method;
  final String path;

  /// The JSON body, as given.
  final String? body;

  @override
  String toString() => '$method $path${body == null ? '' : ' $body'}';
}

/// What a run is given: where the server is, whose token it uses, which
/// kind it writes, and what it checks.
@immutable
final class ConformanceOptions {
  /// [sample] is one record [kind] accepts (without `id` and the version
  /// fields — see [sampleRecord]); [device] is the `X-Device-Id` of every
  /// write; [only] names groups or check ids (empty: every check).
  ConformanceOptions({
    required this.baseUrl,
    required String token,
    this.kind = 'todos',
    Map<String, Object?>? sample,
    this.device = 'conformance',
    this.only = const {},
    this.feed = FeedKind.none,
    String? feedPath,
    this.throttle,
    this.requestTimeout = const Duration(seconds: 15),
  }) : authorization = token.trim().contains(' ')
           ? token.trim()
           : 'Bearer ${token.trim()}',
       sample = sample ?? const {'title': 'Conformance check'},
       feedPath = feedPath ?? feed.defaultPath {
    if (kind.trim().isEmpty) {
      throw ArgumentError.value(kind, 'kind', 'must not be empty');
    }
  }

  /// The API's base URL; every path is resolved below it, as RestTransport
  /// resolves them.
  final Uri baseUrl;

  /// The `Authorization` header: `Bearer <token>`, or the value as it was
  /// given when it names its scheme (`Token abc`).
  final String authorization;

  /// The kind the run writes and pulls (`/todos`).
  final String kind;

  /// One record the kind accepts, as given.
  final Map<String, Object?> sample;

  /// The `X-Device-Id` the kit's writes carry.
  final String device;

  /// Groups or check ids to run; empty runs every check.
  final Set<String> only;

  final FeedKind feed;

  /// The feed's path below the base URL's origin.
  final String feedPath;

  final ThrottleHook? throttle;

  /// The longest the kit waits for one answer.
  final Duration requestTimeout;

  /// The fields the server keeps for itself, which a sample must not set:
  /// the id is the kit's, the versions are the server's, `_baseUpdatedAt`
  /// is what the kit sends to say which version a write is based on.
  static const reservedFields = {
    ...SyncFields.idFields,
    ...SyncFields.updatedAtFields,
    ...SyncFields.deletedAtFields,
    '_baseUpdatedAt',
  };

  /// [sample] without the [reservedFields].
  Map<String, Object?> get sampleRecord => {
    for (final MapEntry(:key, :value) in sample.entries)
      if (!reservedFields.contains(key)) key: value,
  };

  /// The [reservedFields] [sample] named, which the kit leaves out.
  List<String> get droppedSampleFields => [
    for (final key in sample.keys)
      if (reservedFields.contains(key)) key,
  ];

  /// Whether the check [id] of [group] is to run.
  bool selects(String id, String group) =>
      only.isEmpty || only.contains(id) || only.contains(group);
}
