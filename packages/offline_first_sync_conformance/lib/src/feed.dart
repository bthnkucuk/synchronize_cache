import 'dart:async';
import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/options.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:web_socket_channel/io.dart';

/// `feed.*`: the live feed `--feed` names, read as the wake listener's
/// channels read it (`sync_socket_wake_listener`: `WebSocketWakeChannel`,
/// `SocketIoWakeChannel`).
const feedChecks = <Check>[
  Check(
    id: 'feed.refuse',
    group: 'feed',
    layer: Layer.client,
    title: 'An unknown token is refused in a way the client reads',
    contract:
        'Refuse a connection whose credentials you do not accept in a way the '
        'client can read as a refusal: it then renews the sign-in and '
        'connects again at once, instead of retrying a stale token with '
        'backoff. … a close with `4401`, `4403` or `1008`, or the handshake '
        'answered `401` / `403` … the connection middleware\'s error — the '
        'client\'s `connect_error`.',
    section: 'Live Feed: Telling Apps What Changed',
    why:
        'An app whose sign-in expired retries the feed with the stale token '
        'on its backoff, and hears no change until it signs in for another '
        'reason; a feed that takes any token tells anybody.',
    tier: Tier.optional,
    run: _refuse,
  ),
  Check(
    id: 'feed.wake',
    group: 'feed',
    layer: Layer.client,
    title: 'A write wakes the user\'s app within a second',
    contract:
        'A wake names the kind; it may also name the record and the device '
        'that wrote it — the request\'s `X-Device-Id` … Send it after the '
        'write is committed, to the writing user\'s apps only.',
    section: 'Live Feed: Telling Apps What Changed',
    why:
        'Changes reach the other devices only at their next sync: the live '
        'feed does not do what it is for.',
    tier: Tier.optional,
    run: _wake,
  ),
];

/// The token alone, without its scheme: what a feed is signed in with.
String _rawToken(String authorization) {
  final parts = authorization.trim().split(' ');
  return parts.length > 1 ? parts.sublist(1).join(' ') : parts.first;
}

String _noFeed() =>
    'No live feed was named (--feed ws or --feed socketio): the feed is '
    'optional.';

/// What a connection attempt came to.
final class _Attempt {
  _Attempt(this.what);

  final String what;
  bool connected = false;
  bool refused = false;
  String? how;
  final List<Object?> messages = [];
  final _done = Completer<void>();
  void Function()? _close;
  void Function(Object? message)? onMessage;

  void receive(Object? message) {
    messages.add(message);
    onMessage?.call(message);
  }

  /// The attempt is over: the first reason given is the one kept.
  void end(String why, {bool refusal = false}) {
    if (_done.isCompleted) return;
    refused = refusal;
    how = why;
    _done.complete();
  }

  void close() {
    _close?.call();
  }
}

/// [error] as evidence, without [token]: dart:io names the URL of a
/// handshake that was not upgraded — "Connection to
/// 'http://host/ws?token=…' was not upgraded" — and the evidence goes into
/// the report, which never holds the token.
String _withoutToken(Object error, String token) {
  var text = '$error';
  if (token.isEmpty) return text;
  for (final form in {
    token,
    Uri.encodeQueryComponent(token),
    Uri.encodeComponent(token),
  }) {
    text = text.replaceAll(form, '…');
  }
  return text;
}

Future<_Attempt> _ws(CheckContext ctx, String token) async {
  final base = ctx.options.baseUrl;
  final url = base.replace(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    path: ctx.options.feedPath,
    queryParameters: {'token': token},
  );
  final attempt = _Attempt('GET ${url.path}?token=…');
  final channel = IOWebSocketChannel.connect(url);
  attempt._close = () => unawaited(channel.sink.close().catchError((_) {}));
  final subscription = channel.stream.listen(
    attempt.receive,
    onDone: () {
      final code = channel.closeCode;
      attempt.end(
        'closed with ${code ?? 'no code'}'
        '${channel.closeReason?.isNotEmpty ?? false ? ' (${channel.closeReason})' : ''}',
        refusal: const {1008, 4401, 4403}.contains(code),
      );
    },
    onError: (Object error) => attempt.end(
      'failed: ${_withoutToken(error, token)}',
      refusal: RegExp(r'status code:? (401|403)\b').hasMatch('$error'),
    ),
    cancelOnError: true,
  );
  try {
    await channel.ready.timeout(ctx.options.requestTimeout);
    attempt.connected = true;
  } on Object catch (error) {
    attempt.end(
      'the handshake failed: ${_withoutToken(error, token)}',
      refusal: RegExp(r'status code:? (401|403)\b').hasMatch('$error'),
    );
  }
  final close = attempt._close;
  attempt._close = () {
    unawaited(subscription.cancel());
    close?.call();
  };
  return attempt;
}

Future<_Attempt> _socketIo(CheckContext ctx, String token) async {
  final base = ctx.options.baseUrl;
  final origin = base.replace(path: '', query: null).toString();
  final attempt = _Attempt('socket.io ${ctx.options.feedPath}, auth {token}');
  final socket = io.io(
    origin.endsWith('/') ? origin.substring(0, origin.length - 1) : origin,
    io.OptionBuilder()
        .setTransports(['websocket'])
        .setPath(ctx.options.feedPath)
        .enableForceNew()
        .disableReconnection()
        .setAuth({'token': token})
        .build(),
  );
  attempt._close = socket.dispose;
  final connected = Completer<void>();
  socket
    ..onConnect((_) {
      attempt.connected = true;
      if (!connected.isCompleted) connected.complete();
    })
    ..onConnectError((error) {
      final message = error is Map ? error['message'] : error;
      attempt.end(
        'connect_error: $message',
        // The middleware said no: socket.io gives up on the socket.
        refusal: !socket.active,
      );
      if (!connected.isCompleted) connected.complete();
    })
    ..onDisconnect((reason) => attempt.end('disconnected: $reason'))
    ..on('sync:wake', (data) {
      var payload = data;
      if (data is List) {
        final ack = data.isEmpty ? null : data.last;
        if (ack is Function) Function.apply(ack, const [null]);
        payload = data.isEmpty ? null : data.first;
      }
      attempt.receive(payload);
    });
  await connected.future.timeout(
    ctx.options.requestTimeout,
    onTimeout: () => attempt.end('no answer to the CONNECT'),
  );
  return attempt;
}

Future<_Attempt> _open(CheckContext ctx, String token) =>
    ctx.options.feed == FeedKind.ws ? _ws(ctx, token) : _socketIo(ctx, token);

Future<Verdict> _refuse(CheckContext ctx) async {
  if (ctx.options.feed == FeedKind.none) return Verdict.skip(_noFeed());
  final attempt = await _open(ctx, '${ctx.fixtures.prefix}not-a-token');
  try {
    // A feed that accepts the upgrade and closes it says so at once.
    await attempt._done.future.timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    if (attempt.refused) {
      return Verdict.pass(
        '${attempt.what} with an unknown token: ${attempt.how} — read as a '
        'refusal, so the client renews its sign-in.',
      );
    }
    if (attempt.how == null) {
      return Verdict.fail(
        '${attempt.what} with an unknown token: connected, and still open '
        'after 2 s — the feed takes any token.',
      );
    }
    return Verdict.fail(
      '${attempt.what} with an unknown token: ${attempt.how} — the client '
      'reads that as a lost connection and retries with backoff, not as a '
      'refused sign-in.',
    );
  } finally {
    attempt.close();
  }
}

Future<Verdict> _wake(CheckContext ctx) async {
  if (ctx.options.feed == FeedKind.none) return Verdict.skip(_noFeed());
  final kind = ctx.options.kind;
  final attempt = await _open(ctx, _rawToken(ctx.options.authorization));
  try {
    if (!attempt.connected) {
      return Verdict.fail(
        '${attempt.what} with the run\'s token did not connect: '
        '${attempt.how}.',
      );
    }
    // A hello, a catch-up: whatever came before the write is not a wake.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final before = attempt.messages.length;
    final version = await ctx.fixtures.create('feed');
    final written = DateTime.now();
    Map<String, Object?>? matchWake(Object? message) {
      final payload = message is String ? _json(message) : message;
      if (payload is Map &&
          payload['kind'] == kind &&
          (payload['id'] == null || payload['id'] == version.id)) {
        return payload.cast<String, Object?>();
      }
      return null;
    }

    Map<String, Object?>? wake;
    for (final message in attempt.messages.skip(before)) {
      wake = matchWake(message);
      if (wake != null) break;
    }
    if (wake == null) {
      final arrived = Completer<Map<String, Object?>?>();
      attempt.onMessage = (message) {
        if (arrived.isCompleted) return;
        final matched = matchWake(message);
        if (matched != null) arrived.complete(matched);
      };
      try {
        wake = await arrived.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
      } finally {
        attempt.onMessage = null;
      }
    }
    final took = DateTime.now().difference(written);
    if (wake == null) {
      return Verdict.fail(
        'Connected (${attempt.what}); after the kit wrote ${version.id}, no '
        'wake for "$kind" came within 5 s'
        '${attempt.messages.length > before ? ' (other messages did: '
                  '${attempt.messages.skip(before).take(3).map((m) => jsonEncode('$m')).join(', ')})' : ''}.',
      );
    }
    final named = [
      if (wake['id'] == version.id) 'the record',
      if (wake['device'] == ctx.options.device) 'the device (X-Device-Id)',
    ];
    final evidence =
        'Connected (${attempt.what}); the kit wrote ${version.id} and the '
        'wake ${jsonEncode(wake)} came ${took.inMilliseconds} ms after the '
        'write\'s answer'
        '${named.isEmpty ? '' : ', naming ${named.join(' and ')}'}.';
    if (took > const Duration(seconds: 1)) {
      return Verdict.fail('$evidence Later than a second.');
    }
    return Verdict.pass(evidence);
  } finally {
    attempt.close();
  }
}

Object? _json(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}
