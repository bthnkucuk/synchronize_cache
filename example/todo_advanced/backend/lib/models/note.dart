import 'package:json_annotation/json_annotation.dart';
import 'package:todo_advanced_backend/models/sync_record.dart';

part 'note.g.dart';

/// Note model for the backend — the example's second synced kind.
///
/// Notes exist so the app can show that a single sync engine carries more
/// than one table, and that each kind can use its own conflict strategy
/// (todos ask the user, notes merge automatically).
///
/// Uses snake_case for JSON serialization.
@JsonSerializable(fieldRename: FieldRename.snake)
class Note implements SyncRecord {
  Note({
    required this.id,
    required this.userId,
    this.deviceId,
    required this.title,
    this.body,
    this.pinned = false,
    this.attachmentUrl,
    required this.updatedAt,
    this.deletedAt,
  });

  factory Note.fromJson(Map<String, dynamic> json) => _$NoteFromJson(json);

  @override
  final String id;
  @override
  final String userId;
  @override
  final String? deviceId;
  final String title;
  final String? body;
  final bool pinned;

  /// Where the note's attachment can be downloaded, or `null` when the note
  /// has none.
  ///
  /// The attachment — a transcript, a scanned page, anything longer than the
  /// note itself — deliberately does not travel with this row: only its
  /// address does, and whoever wants the text fetches it from
  /// `GET /attachments/{id}`. That is what makes the example realistic for a
  /// client that has to index text it does not own: the document can arrive
  /// long after the note, fail, or never show up at all.
  ///
  /// Set by `POST /simulate/attach`, and kept by any write that does not
  /// mention `attachment_url`.
  final String? attachmentUrl;
  @override
  final DateTime updatedAt;
  @override
  final DateTime? deletedAt;

  @override
  Map<String, dynamic> toJson() => _$NoteToJson(this);

  Note copyWith({
    String? id,
    String? title,
    String? body,
    bool? pinned,
    String? attachmentUrl,
    DateTime? updatedAt,
    DateTime? deletedAt,
    String? deviceId,
  }) {
    return Note(
      id: id ?? this.id,
      // Not a parameter: a copy never changes hands.
      userId: userId,
      deviceId: deviceId ?? this.deviceId,
      title: title ?? this.title,
      body: body ?? this.body,
      pinned: pinned ?? this.pinned,
      attachmentUrl: attachmentUrl ?? this.attachmentUrl,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }
}
