import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

/// A `dependsOn` entry resolved against the child table: where the parent id
/// is, and whose rows they are.
@internal
final class DependencyBinding {
  const DependencyBinding({
    required this.table,
    required this.parentIdColumn,
    required this.userColumn,
  });

  /// The table holding the child rows.
  final TableInfo<Table, Object?> table;

  /// Column of [table] holding the id of the parent row.
  final GeneratedColumn<String> parentIdColumn;

  /// The child's own user column, when it has one under the same name the
  /// parent uses. Without it the owner is read from the parent row.
  final GeneratedColumn<Object>? userColumn;
}
