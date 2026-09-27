import 'package:drift/drift.dart';

/// A table whose rows belong to a row of an indexed table — the paragraphs of
/// a note, the items of a list.
///
/// The `content` callback of the parent reads them, so the engine has to know
/// that changing one of them changes the parent's document:
///
/// ```dart
/// SearchableTable.of(
///   db.projectNotes,
///   content: (note) => noteText(db, note),
///   dependsOn: [SearchDependency(db.noteNodes, parentId: db.noteNodes.noteId)],
/// )
/// ```
///
/// Inserting, changing or deleting a child row queues its parent; moving a
/// child to another parent queues both.
final class SearchDependency {
  /// [parentId] is the column of [child] that holds the id of the row it
  /// belongs to. Throws an [ArgumentError] when it is a column of another
  /// table — the mistake that would otherwise produce a trigger that never
  /// fires.
  SearchDependency(this.child, {required this.parentId}) {
    final column = parentId;
    if (column is! GeneratedColumn<String>) {
      throw ArgumentError.value(
        parentId,
        'parentId',
        'must be a text column of the table itself, as in '
            'SearchDependency(db.noteNodes, parentId: db.noteNodes.noteId)',
      );
    }
    if (column.tableName != child.actualTableName) {
      throw ArgumentError.value(
        column.$name,
        'parentId',
        'is column "${column.$name}" of table "${column.tableName}", not of '
            'the dependency "${child.actualTableName}". Pass the column of '
            'the child table that holds the parent id',
      );
    }
  }

  /// The table that holds the child rows.
  final TableInfo<Table, Object?> child;

  /// Column of [child] holding the id of the parent row.
  final Column<String> parentId;
}
