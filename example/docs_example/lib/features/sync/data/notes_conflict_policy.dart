import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How notes settle a conflict: by themselves, without asking anybody.
///
/// Todos use [ConflictStrategy.manual] and stop to ask (`ConflictHandler`).
/// Notes take the field-preserving merge — the title changed here, the body
/// changed on the other device, both survive — so the two kinds show the
/// two ends of the range in one app. [log] gets one line per conflict
/// saying what was kept from where: the sync log.
///
/// ### Why this is a resolver and not `ConflictStrategy.autoPreserve`
///
/// `autoPreserve` always answers with `AcceptMerged`, and the engine drops
/// `AcceptMerged` for anything that is not an upsert. A queued *delete* that
/// meets an edit on the server would never be resolved: the operation stays
/// in the outbox, is retried by every sync, and never counts as stuck,
/// because conflicts do not touch the retry budget. So notes run the same
/// merge through the manual hook, where a delete can be answered with
/// something the engine acts on.
Future<ConflictResolution> resolveNoteConflict(
  Conflict conflict, {
  required void Function(String message) log,
}) async {
  // A queued delete has no payload: the empty map is the only sign of one,
  // because `Conflict` does not carry the operation's type.
  if (conflict.localData.isEmpty) {
    final title = conflict.serverData['title'];
    log(
      'Note "$title" was edited on another device while you deleted it here '
      '— the edit wins and the note comes back. Delete it again if you '
      'still want it gone.',
    );
    // An edit beats a delete: the only automatic answer that destroys
    // nothing. The note comes back with the other device's text, and
    // deleting it again is one tap; the other way round, the other device's
    // work would be gone without a trace.
    return const AcceptServer();
  }

  final merged = ConflictUtils.preservingMerge(
    conflict.localData,
    conflict.serverData,
    changedFields: conflict.changedFields,
  );

  // `serverFields` is every field not taken from this device — the ones both
  // devices hold the same as well. "Which field came from where" is only a
  // question for the fields where they differ, so only those are named.
  bool differs(String field) =>
      conflict.localData[field] != conflict.serverData[field];
  log(
    'Note "${merged.data['title']}" merged automatically — '
    '${_fields('this device', merged.localFields.where(differs))}, '
    '${_fields('the other device', merged.serverFields.where(differs))}.',
  );

  return AcceptMerged(
    merged.data,
    mergeInfo: MergeInfo(
      localFields: merged.localFields,
      serverFields: merged.serverFields,
    ),
  );
}

String _fields(String who, Iterable<String> fields) =>
    fields.isEmpty ? 'nothing from $who' : '${fields.join(', ')} from $who';
