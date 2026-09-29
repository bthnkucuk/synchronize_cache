import 'dart:convert';

import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/model/failure_reason.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// What the tab that runs the sync of a user tells the tabs of the device
/// that follow (SD-1): how its last run went, and where its live feed
/// stands. A tab that follows runs nothing and opens no feed, so its own
/// panel said "No sync yet on this device" and "Live updates: off" while
/// the lead tab had run hundreds of runs with its feed connected (QA round
/// 3's N20, N21); it shows this instead — "in the other tab".
@immutable
final class LeadNews {
  const new({this.lastSync, this.live});

  /// The lead tab's last run.
  final LastSyncSummary? lastSync;

  /// The lead tab's live feed.
  final LiveUpdatesStatus? live;

  /// The news as the channel between the tabs carries it.
  String encode() => jsonEncode({
    if (lastSync case final last?)
      'lastSync': {
        'what': last.what,
        'at': last.at.toUtc().toIso8601String(),
        'pushed': last.stats.pushed,
        'pulled': last.stats.pulled,
        'conflicts': last.stats.conflicts,
        'conflictsResolved': last.stats.conflictsResolved,
        'errors': last.stats.errors,
        'forced': last.forced,
        if (last.echoes > 0) 'echoes': last.echoes,
        if (last.readAgain > 0) 'readAgain': last.readAgain,
        'stuckOps': last.stuckOps,
        if (last.firstError case final error?)
          'firstError': {
            'words': error.words,
            'environmental': error.environmental,
          },
      },
    if (live case final live?)
      'live': {
        'enabled': live.enabled,
        'state': live.state.name,
        'clients': ?live.clients,
      },
  });

  /// What [encode] wrote; `null` for anything else.
  static LeadNews? decode(String text) {
    try {
      final json = (jsonDecode(text) as Map).cast<String, Object?>();
      final last = (json['lastSync'] as Map?)?.cast<String, Object?>();
      final live = (json['live'] as Map?)?.cast<String, Object?>();
      final error = (last?['firstError'] as Map?)?.cast<String, Object?>();
      return LeadNews(
        lastSync: last == null
            ? null
            : LastSyncSummary(
                what: last['what']! as String,
                at: DateTime.parse(last['at']! as String),
                stats: SyncStats(
                  pushed: last['pushed'] as int? ?? 0,
                  pulled: last['pulled'] as int? ?? 0,
                  conflicts: last['conflicts'] as int? ?? 0,
                  conflictsResolved: last['conflictsResolved'] as int? ?? 0,
                  errors: last['errors'] as int? ?? 0,
                ),
                forced: last['forced'] as int? ?? 0,
                echoes: last['echoes'] as int? ?? 0,
                readAgain: last['readAgain'] as int? ?? 0,
                stuckOps: last['stuckOps'] as int? ?? 0,
                firstError: error == null
                    ? null
                    : FailureReason(
                        error['words']! as String,
                        environmental: error['environmental'] as bool? ?? false,
                      ),
              ),
        live: live == null
            ? null
            : LiveUpdatesStatus(
                enabled: live['enabled'] as bool? ?? false,
                state:
                    LiveUpdatesState.values.asNameMap()[live['state']] ??
                    LiveUpdatesState.off,
                clients: live['clients'] as int?,
              ),
      );
    } on Object {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LeadNews && other.lastSync == lastSync && other.live == live;

  @override
  int get hashCode => Object.hash(lastSync, live);
}
