import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

/// How notes settle a conflict: by themselves, without asking anybody.
///
/// Todos use [ConflictStrategy.manual] and stop to ask (`ConflictHandler`).
/// Notes take the field-preserving merge — the title changed here, the body
/// changed on the other device, both survive — so the two kinds show the
/// two ends of the range in one app. [log] gets one line per conflict
/// saying what was kept from where: the sync log.
///
/// An edit beats a delete, whichever device deleted: a note deleted here
/// and edited there comes back with the other device's text; a note edited
/// here and deleted there comes back with the edit (`Conflict.isDelete`,
/// `Conflict.isServerDeleted`).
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
  // Deleted here, edited on another device.
  if (conflict.isDelete) {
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

  // Edited here, deleted on another device: the same rule the other way
  // round. The merge takes the system fields from the server — the
  // tombstone's `deleted_at` among them — so left as it is, the edit would
  // go into a deleted note, and the note would be gone with it. It comes
  // back instead, with the edit: what the other device had when it deleted
  // it, and what was changed here over it.
  if (conflict.isServerDeleted) {
    final revived = {...merged.data, SyncFields.deletedAtSnake: null};
    log(
      'Note "${revived['title']}" was deleted on another device while you '
      'edited it here — the edit wins and the note comes back. Delete it '
      'again if you still want it gone.',
    );
    return AcceptMerged(
      revived,
      mergeInfo: MergeInfo(
        localFields: {...merged.localFields, SyncFields.deletedAtSnake},
        serverFields: merged.serverFields.difference({
          SyncFields.deletedAtSnake,
        }),
      ),
    );
  }

  // `serverFields` holds the fields where the merge took the server's value
  // and it differs from this device's — the server's version stamps among
  // them, which nobody would call "the other device's". `localFields` holds
  // what this device changed, also where the two already agree: only a
  // field that differs came from here.
  bool differs(String field) =>
      conflict.localData[field] != conflict.serverData[field];
  log(
    'Note "${merged.data['title']}" merged automatically — '
    '${_fields('this device', merged.localFields.where((field) => differs(field) && _isUsers(field)))}, '
    '${_fields('the other device', merged.serverFields.where(_isUsers))}.',
  );

  return AcceptMerged(
    merged.data,
    mergeInfo: MergeInfo(
      localFields: merged.localFields,
      serverFields: merged.serverFields,
    ),
  );
}

/// The device that wrote the row's version: a stamp of the sync's, which
/// every device writes as its own, not a field a user wrote.
const _deviceStamp = 'device_id';

/// A field a user wrote — not one of the fields the sync keeps for itself
/// (the id, the versions, the tombstone), nor the device stamp.
bool _isUsers(String field) =>
    !ConflictUtils.systemFields.contains(field) && field != _deviceStamp;

String _fields(String who, Iterable<String> fields) =>
    fields.isEmpty ? 'nothing from $who' : '${fields.join(', ')} from $who';
