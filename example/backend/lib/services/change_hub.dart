import 'dart:convert';

import 'package:demo_backend/repositories/sync_repository.dart'
    show RecordChanged;

/// Sends one JSON text frame to one connected client.
typedef FrameSink = void Function(String frame);

/// The live change feed behind `GET /ws`.
///
/// Sync is a pull model: an app only learns about other devices' writes when
/// its timer fires or the user presses "Get changes". This hub is the one
/// push in the system, and it deliberately pushes as little as possible —
/// *that* a kind changed, never the row itself. The client answers with a
/// normal pull, so the data still travels over the one code path that knows
/// about paging, tombstones and conflicts.
///
/// One room per user: an app is registered under the user its token signed
/// in (`routes/ws.dart`), hears the changes of that user's records and
/// nobody else's, and its `hello` counts that user's apps. Nothing of one
/// user's — not a kind, not an id — reaches another's app.
///
/// It is deliberately free of `WebSocketChannel`: a listener is just a
/// function that takes a frame, which keeps it unit-testable and keeps the
/// socket plumbing in `routes/ws.dart`.
///
/// The feed has a second shape, socket.io's (`/socket_io/`,
/// `SocketIoFeed`), with rooms of its own: the hub tells it of every change
/// it announces ([alsoTell]), so a write is announced once and said on both.
/// Its apps count in no `hello`: that is `/ws`'s.
class ChangeHub {
  /// [alsoTell] hear every change this hub announces, after its own apps.
  ChangeHub({this._alsoTell = const []});

  final List<RecordChanged> _alsoTell;

  /// The connected apps, by user, each under its token.
  final Map<String, Map<int, FrameSink>> _rooms = {};

  /// Whose room each connected app is in, by its token.
  final Map<int, String> _userOf = {};
  int _nextToken = 0;

  /// How many apps are listening right now, over every user.
  int get clientCount => _userOf.length;

  /// How many apps of [userId] are listening right now.
  int clientCountOf(String userId) => _rooms[userId]?.length ?? 0;

  /// Registers [sink] in the room of [userId] and returns the token needed
  /// to [remove] it again.
  int add(String userId, FrameSink sink) {
    final token = _nextToken++;
    (_rooms[userId] ??= {})[token] = sink;
    _userOf[token] = userId;
    return token;
  }

  /// Unregisters a client. Safe to call twice (a socket can report both an
  /// error and completion).
  void remove(int token) {
    final userId = _userOf.remove(token);
    if (userId == null) return;
    final room = _rooms[userId]!..remove(token);
    if (room.isEmpty) _rooms.remove(userId);
  }

  /// The frame an app of [userId] receives right after it connects.
  ///
  /// `clients` counts that user's apps, this one included, so the first tab
  /// sees `1` and the second sees `2` — enough for the app to say "another
  /// of your apps is online". Other users' apps are none of its business.
  String helloFrame(String userId) =>
      jsonEncode({'type': 'hello', 'clients': clientCountOf(userId)});

  /// Tells the apps of [userId] that one of their records changed.
  ///
  /// Wired to `SyncRepository.onChanged`, so it covers every write the
  /// server applies: client pushes, deletes and the `/simulate/*` endpoints.
  /// The sender gets the frame back as well. The frame names the user, for
  /// an app that checks, and — when the write said which device it came
  /// from ([device]: the stored version's `device_id`, which the request's
  /// `X-Device-Id` sets) — the device: an app skips the frames of its own
  /// writes by that, instead of comparing versions to guess (QA F11). A
  /// frame without a device is one nobody said the device of.
  void recordChanged({
    required String kind,
    required String id,
    required String userId,
    required DateTime at,
    String? device,
  }) {
    _send(
      userId,
      jsonEncode({
        'type': 'changed',
        'kind': kind,
        'userId': userId,
        'id': id,
        'at': at.toUtc().toIso8601String(),
        'device': ?device,
      }),
    );
    for (final listener in _alsoTell) {
      listener(kind: kind, id: id, userId: userId, at: at, device: device);
    }
  }

  /// Sends [frame] to every app of [userId], dropping the ones that have
  /// gone away.
  ///
  /// Writing to a socket that closed between the last read and now throws;
  /// one dead tab must not stop the others from being woken.
  void _send(String userId, String frame) {
    final room = _rooms[userId];
    if (room == null) return;
    for (final entry in room.entries.toList()) {
      try {
        entry.value(frame);
      } on Object {
        remove(entry.key);
      }
    }
  }
}
