import 'package:meta/meta.dart';
import 'package:offline_first_sync_drift/src/syncable_table.dart';

/// The kinds a push — or anything else that acts on the outbox for an
/// engine — works on: [requested] when every kind in it has a table in
/// [tables], the kinds of [tables] when it is `null`, and an [ArgumentError]
/// naming the parameter [name] otherwise.
///
/// An engine sends its own kinds only. Another engine on the same database
/// queues its operations in the same outbox; taken by this one they went out
/// with the wrong transport (QA N17).
@internal
Set<String> ownKindsOf(
  Map<String, SyncableTable<dynamic>> tables,
  Set<String>? requested,
  String name,
) {
  if (requested == null) return tables.keys.toSet();
  final foreign = [
    for (final kind in requested)
      if (!tables.containsKey(kind)) kind,
  ]..sort();
  if (foreign.isEmpty) return requested;
  final own = tables.keys.toList()..sort();
  throw ArgumentError.value(
    requested,
    name,
    'names ${foreign.length == 1 ? 'a kind' : 'kinds'} this engine has no '
    'table for: ${foreign.join(', ')}. It syncs '
    '${own.isEmpty ? 'nothing' : own.join(', ')}; another engine on the '
    'same database sends its own kinds',
  );
}
