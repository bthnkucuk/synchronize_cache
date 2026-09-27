import 'package:flutter/foundation.dart' show immutable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// Why a sync did not get through, in words a user can act on.
///
/// [environmental] is the distinction the retry budget turns on: a failure
/// that is not the change's fault (no connection, an expired sign-in, a
/// server that is down, "slow down") costs no attempt, so the change waits
/// instead of ever becoming stuck.
@immutable
class FailureReason {
  const FailureReason(this.words, {required this.environmental});

  final String words;
  final bool environmental;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FailureReason &&
          other.words == words &&
          other.environmental == environmental;

  @override
  int get hashCode => Object.hash(words, environmental);

  @override
  String toString() => 'FailureReason($words, environmental: $environmental)';
}

/// [info], the error the engine classified, in words.
FailureReason describeFailure(SyncErrorInfo info) {
  final status = info.statusCode;
  final words = switch (info.category) {
    SyncErrorCategory.network => 'No connection to the server',
    SyncErrorCategory.auth => 'Your sign-in has expired',
    SyncErrorCategory.server =>
      'The server is having trouble'
          '${status == null ? '' : ' (HTTP $status)'}',
    SyncErrorCategory.parse => 'The server sent something we cannot read',
    SyncErrorCategory.database => 'This device could not store the change',
    SyncErrorCategory.conflict => 'Someone else changed this item',
    SyncErrorCategory.unknown => switch (status) {
      null =>
        info.message == null || info.message!.isEmpty
            ? 'The change could not be sent'
            : info.message!,
      408 || 425 => 'The request took too long; it will be tried again',
      429 => 'The server asked us to slow down',
      >= 500 => 'The server is having trouble (HTTP $status)',
      _ => 'The server refused this item (HTTP $status)',
    },
  };
  return FailureReason(words, environmental: info.isEnvironmental);
}
