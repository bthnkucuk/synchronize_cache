import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// What `GET /simulate/state` says the signed-in user has armed: each hook
/// under its own name (`fail_writes`, `delay`, …), with what is left of it,
/// in the shape of the body that armed it.
@immutable
final class ArmedSimulations {
  const new(this.slots);

  /// Nothing armed.
  static const none = ArmedSimulations({});

  final Map<String, Map<String, Object?>> slots;

  /// Whether every write of this user fails with [status] — not one record.
  bool failsWrites(int status) {
    final slot = slots['fail_writes'];
    return slot != null && slot['status'] == status && slot['id'] == null;
  }

  /// The one record whose writes fail, when `fail_writes` names one.
  String? get poisonedId => slots['fail_writes']?['id'] as String?;

  /// Whether the sync API — not the attachment downloads — is slowed down.
  bool get delaysSync => slots['delay']?['target'] == 'api';

  /// Whether the attachment downloads fail or are slowed down.
  bool get breaksAttachments =>
      slots.containsKey('fail_attachments') ||
      slots['delay']?['target'] == 'attachments';

  @override
  bool operator ==(Object other) =>
      other is ArmedSimulations &&
      mapEquals(
        {
          for (final MapEntry(:key, :value) in other.slots.entries)
            key: '$value',
        },
        {for (final MapEntry(:key, :value) in slots.entries) key: '$value'},
      );

  @override
  int get hashCode => Object.hashAllUnordered([
    for (final MapEntry(:key, :value) in slots.entries) '$key=$value',
  ]);

  @override
  String toString() => 'ArmedSimulations($slots)';
}

/// The server has no record [id] for the other device to change: this
/// device holds one the server does not — kept from before the server
/// started again (the dev backend forgets everything when it does), or
/// deleted there. The hook answered `404` (QA round 3's N27: the toast was
/// the raw "Bad state: /simulate/prioritize failed: 404 …").
final class NotOnServer implements Exception {
  const new(this.id);

  /// The record this device has and the server does not.
  final String id;

  @override
  String toString() => 'The server has no record "$id"';
}

/// What the Sync lab does *to the server*, as if it were another device of
/// the signed-in user — the earlier demo's `LabActions`.
///
/// It goes through the session's own client — the user's token, renewed
/// after a `401` — and not through the device's network switch: the lab's
/// "no connection" must cut this device off without also cutting off the
/// pretend other device, or no experiment could be armed while offline.
/// The backend arms what the lab asks for *for that user*: only their
/// requests use it up, disarming it clears nobody else's, and the "another
/// device edited it" hooks touch only their records.
final class LabActions {
  new({required this.backendUrl, required this.user, required this._client});

  /// The device the pretend other device says it is (`X-Device-Id`): what
  /// it writes is stamped with it, and the sync log names it when it tells
  /// where a change came from.
  static const device = 'LAB';

  /// What every request of the pretend device carries.
  static const _as = {'X-Device-Id': device};

  final Uri backendUrl;

  /// The signed-in user the pretend other device belongs to.
  final String user;

  /// The session's client; the session closes it.
  final http.Client _client;

  /// Makes the next [requests] writes fail with [status].
  ///
  /// With [entityId] only that one record fails, and only it uses up a slot:
  /// that is the difference between "everything is stuck" and "one poisoned
  /// item is stuck".
  Future<void> failWrites({
    required int status,
    int requests = 6,
    String? entityId,
  }) => _post('/simulate/fail_writes', {
    'status': status,
    'requests': requests,
    'id': ?entityId,
  });

  /// Disarms [failWrites].
  Future<void> stopFailingWrites() =>
      _post('/simulate/fail_writes', {'status': 503, 'requests': 0});

  /// Makes the server refuse this user's next [handshakes] live-feed
  /// connections with `4401`, as it refuses a token it forgot — while the
  /// token stays good for everything else (`POST /simulate/refuse_feed`).
  ///
  /// Only the feed can notice it, so only the feed's own reading of a
  /// refusal — sign in again, connect at once — can make it good (QA round
  /// 3's N12). The server that forgot the sign-in itself (`/auth/logout`)
  /// could not show that: the lab's own next request met the `401` first,
  /// and signed in again before the feed was ever refused.
  Future<void> refuseFeed({int handshakes = 1}) =>
      _post('/simulate/refuse_feed', {'handshakes': handshakes});

  /// Makes the next request answer only after [milliseconds].
  Future<void> delayNextRequest({int milliseconds = 6000}) =>
      _post('/simulate/delay', {'milliseconds': milliseconds, 'requests': 1});

  /// Disarms [delayNextRequest] (and [delayAttachments]: the user has one
  /// delay, for one of the two).
  Future<void> stopDelaying() =>
      _post('/simulate/delay', {'milliseconds': 0, 'requests': 0});

  /// What the server has armed for this user right now — what the lab's
  /// ARMED stamps show, rather than what the screen remembers having asked
  /// for: a slot is used up by syncs, and may have been armed from another
  /// tab.
  Future<ArmedSimulations> armed() async {
    final response = await _send(
      () => _client.get(backendUrl.resolve('/simulate/state'), headers: _as),
    );
    if (response.statusCode != 200) {
      throw StateError(
        '/simulate/state failed: ${response.statusCode} ${response.body}',
      );
    }
    final armed = (jsonDecode(response.body) as Map<String, dynamic>)['armed'];
    return ArmedSimulations({
      for (final MapEntry(:key, :value)
          in (armed as Map<String, dynamic>).entries)
        key: (value as Map<String, dynamic>).cast<String, Object?>(),
    });
  }

  /// Another device attaches a document to a note.
  ///
  /// The text is stored on the server; the note only learns the *address*
  /// of it, at the next pull. Downloading it is the search engine's
  /// `content` callback — which is the whole reason this button exists.
  Future<void> attachToNote(String id, {required String text}) => _post(
    '/simulate/attach',
    {'id': id, 'text': text, 'user': user},
    record: id,
  );

  /// Makes the next [requests] attachment downloads fail with [status].
  ///
  /// Nothing else consumes these: an armed [failWrites] is untouched by a
  /// download, so "the sync is broken" and "the document behind this note
  /// is broken" stay separate experiments.
  Future<void> failAttachments({int status = 503, int requests = 2}) => _post(
    '/simulate/fail_attachments',
    {'status': status, 'requests': requests},
  );

  /// Disarms [failAttachments].
  Future<void> stopFailingAttachments() =>
      _post('/simulate/fail_attachments', {'status': 503, 'requests': 0});

  /// Makes the next [requests] attachment downloads answer only after
  /// [milliseconds]. The sync API is not slowed down by this.
  Future<void> delayAttachments({int milliseconds = 6000, int requests = 1}) =>
      _post('/simulate/delay', {
        'milliseconds': milliseconds,
        'requests': requests,
        'target': 'attachments',
      });

  /// Another device changes a todo's priority.
  Future<void> editTodoElsewhere(String id, {int priority = 1}) => _post(
    '/simulate/prioritize',
    {'id': id, 'priority': priority, 'user': user},
    record: id,
  );

  /// Another device edits a note. Only the fields given change.
  Future<void> editNoteElsewhere(String id, {String? title, String? body}) =>
      _post('/simulate/edit_note', {
        'id': id,
        'title': ?title,
        'body': ?body,
        'user': user,
      }, record: id);

  /// Another device changes [fields] of the record [id] of a kind of the
  /// conflict-strategy cases (`/simulate/edit`) — only those.
  Future<void> editElsewhere(
    String kind,
    String id,
    Map<String, Object?> fields,
  ) => _post('/simulate/edit', {
    'kind': kind,
    'id': id,
    'fields': fields,
    'user': user,
  }, record: id);

  /// Another device writes [count] records of a case kind at once
  /// (`/simulate/seed`): ids `{prefix}-1` … `{prefix}-{count}`, each with
  /// [fields] — a record as the app writes it has every field of its model
  /// (QA round 4, N33: tags seeded without a colour, which the app's model
  /// fills in, read as changed at every full resync).
  Future<void> seed(
    String kind,
    int count, {
    String prefix = 'seed',
    Map<String, Object?>? fields,
  }) => _post('/simulate/seed', {
    'kind': kind,
    'count': count,
    'prefix': prefix,
    'fields': ?fields,
    'user': user,
  });

  /// Lets the next [after] list requests through, then fails the next
  /// [requests] with a `503`: a connection that drops in the middle of a
  /// long pull. With [kind] only that kind's list requests count and fail
  /// — a sync pulls every kind at once, and the cut must land on the
  /// kind's own next page. [requests] as many as the transport's attempts
  /// fail the run instead of being retried away.
  Future<void> failListsAfter({
    int after = 1,
    int requests = 1,
    String? kind,
  }) => _post('/simulate/fail_lists', {
    'after': after,
    'requests': requests,
    'status': 503,
    'kind': ?kind,
  });

  /// Makes the server answer the next [requests] writes of [kind] — a
  /// batch that carries one of it included — with `429 Too Many Requests`
  /// and `Retry-After: [retryAfter]` seconds (`/simulate/throttle`).
  Future<void> throttleWrites({
    String? kind,
    int retryAfter = 2,
    int requests = 1,
  }) => _post('/simulate/throttle', {
    'requests': requests,
    'retryAfter': retryAfter,
    'kind': ?kind,
  });

  /// The server forgets this user's tombstones of [kind] — of every kind
  /// when `null` — as a server that keeps deletes only so long does
  /// (`/simulate/purge_tombstones`).
  Future<void> purgeTombstones({String? kind}) =>
      _post('/simulate/purge_tombstones', {'kind': ?kind});

  /// The record [id] of [kind] as the server has it, or `null` when it has
  /// none.
  Future<Map<String, Object?>?> fetch(String kind, String id) async {
    final response = await _send(
      () => _client.get(backendUrl.resolve('/$kind/$id'), headers: _as),
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw StateError(
        'GET /$kind/$id failed: ${response.statusCode} ${response.body}',
      );
    }
    return (jsonDecode(response.body) as Map).cast<String, Object?>();
  }

  /// Another device deletes a record for good.
  Future<void> deleteElsewhere(String kind, String id) async {
    final response = await _send(
      () => _client.delete(
        backendUrl.resolve('/$kind/$id'),
        headers: {'X-Force-Delete': 'true', ..._as},
      ),
    );
    if (response.statusCode >= 300 && response.statusCode != 404) {
      throw StateError(
        'DELETE /$kind/$id failed: ${response.statusCode} ${response.body}',
      );
    }
  }

  /// Another device writes [count] todos, [concurrency] requests at a
  /// time, and returns their ids. Their titles start with [prefix].
  Future<List<String>> writeTodosElsewhere(
    int count, {
    String prefix = 'Written elsewhere',
    int concurrency = 10,
  }) async {
    final ids = [for (var i = 0; i < count; i++) _uuid.v4()];
    for (var start = 0; start < count; start += concurrency) {
      await Future.wait([
        for (var i = start; i < count && i < start + concurrency; i++)
          _put('/todos/${ids[i]}', {
            'id': ids[i],
            'title': '$prefix #${i + 1}',
            'completed': false,
            'priority': 3,
          }),
      ]);
    }
    return ids;
  }

  /// Another device deletes the todos [ids] for good, [concurrency] at a
  /// time.
  Future<void> deleteTodosElsewhere(
    List<String> ids, {
    int concurrency = 10,
  }) async {
    for (var start = 0; start < ids.length; start += concurrency) {
      await Future.wait([
        for (final id in ids.skip(start).take(concurrency))
          deleteElsewhere('todos', id),
      ]);
    }
  }

  Future<void> _put(String path, Map<String, Object?> body) async {
    final response = await _send(
      () => _client.put(
        backendUrl.resolve(path),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
    );
    if (response.statusCode >= 300) {
      throw StateError('PUT $path failed: ${response.statusCode}');
    }
  }

  /// Posts [body] to the hook [path]. For a hook that changes the record
  /// [record], a `404` says the server has no such record: [NotOnServer].
  Future<void> _post(
    String path,
    Map<String, Object?> body, {
    String? record,
  }) async {
    final response = await _send(
      () => _client.post(
        backendUrl.resolve(path),
        headers: {'Content-Type': 'application/json', ..._as},
        body: jsonEncode(body),
      ),
    );
    if (record != null && response.statusCode == 404) {
      throw NotOnServer(record);
    }
    if (response.statusCode >= 300) {
      throw StateError('$path failed: ${response.statusCode} ${response.body}');
    }
  }

  /// Sends [request], and once more after a `401`: the client has signed in
  /// again by then (a restarted server forgets every token), and a button
  /// that fails once for that would only be confusing.
  Future<http.Response> _send(Future<http.Response> Function() request) async {
    final response = await request();
    return response.statusCode == 401 ? request() : response;
  }
}
