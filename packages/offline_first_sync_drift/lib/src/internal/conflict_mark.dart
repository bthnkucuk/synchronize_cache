/// How a conflict that waits for a decision is written down with its
/// operation: in `sync_outbox_meta.last_error`, the one place per operation
/// there is without a new table.
///
/// The text starts with [conflictMarkPrefix] — readable in a database
/// browser — followed by the server's side of the conflict as JSON. It is
/// written when the conflict is detected and stays while a decision is
/// pending; the acknowledgement of the operation removes it with the rest
/// of its metadata, and a failure recorded later replaces it.
library;

import 'dart:convert';

import 'package:offline_first_sync_drift/src/server_timestamp.dart';

/// What a `last_error` that holds a conflict starts with.
const conflictMarkPrefix = 'Unresolved conflict: ';

/// The server's side of a conflict, as written down.
typedef ConflictMark = ({
  Map<String, Object?> serverData,
  DateTime serverTimestamp,
  String? serverVersion,
});

/// The text that marks a conflict with [serverData].
String encodeConflictMark({
  required Map<String, Object?> serverData,
  required DateTime serverTimestamp,
  String? serverVersion,
}) =>
    conflictMarkPrefix +
    jsonEncode({
      'serverData': serverData,
      'serverTimestamp': serverTimestamp.toUtc().toIso8601String(),
      'serverVersion': ?serverVersion,
    }, toEncodable: _encodable);

/// The conflict [lastError] marks, or null when it is an ordinary error (or
/// nothing).
ConflictMark? decodeConflictMark(String? lastError) {
  if (lastError == null || !lastError.startsWith(conflictMarkPrefix)) {
    return null;
  }
  try {
    final json = jsonDecode(
      lastError.substring(conflictMarkPrefix.length),
    ) as Map<String, Object?>;
    return (
      serverData: json['serverData']! as Map<String, Object?>,
      serverTimestamp: parseServerTimestamp(json['serverTimestamp']!),
      serverVersion: json['serverVersion'] as String?,
    );
  } on Object {
    // An error message that happens to start the same way.
    return null;
  }
}

/// A server row from a transport of one's own may hold values JSON does not
/// know; a timestamp is the likeliest.
Object? _encodable(Object? value) =>
    value is DateTime ? value.toUtc().toIso8601String() : value.toString();
