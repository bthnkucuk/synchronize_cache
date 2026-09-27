/// The texts behind the notes' `attachment_url`, keyed by note id.
///
/// Deliberately not a `SyncRepository`: an attachment is not a synced kind
/// and has no version, no tombstone and no conflicts. A note carries only the
/// address of its attachment, and whoever wants the text downloads it from
/// `GET /attachments/{id}` — which is the whole point of the exercise, since
/// that download can be slow, fail, or arrive long after the note did.
///
/// In memory like everything else here; `POST /reset` empties it with the
/// records it belongs to.
class AttachmentStore {
  final Map<String, String> _texts = {};

  /// The text stored under [id], or `null` when nothing was attached to that
  /// note (or the store was cleared since).
  String? get(String id) => _texts[id];

  /// Stores [text] under [id], replacing an earlier attachment.
  ///
  /// Replacing is what a real "the transcript was re-generated" looks like:
  /// the URL in the note stays the same and its content changes, so a client
  /// that cached the old text has to notice the note's new `updated_at`.
  void put(String id, String text) => _texts[id] = text;

  /// Drops every attachment. Used by `POST /reset`.
  void clear() => _texts.clear();
}
