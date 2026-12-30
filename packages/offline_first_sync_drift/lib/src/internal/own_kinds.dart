import 'package:meta/meta.dart';

/// The kinds a push — or anything else that acts on the outbox for an
/// engine — works on: [requested] when every kind in it is in [ownKinds],
/// [ownKinds] when it is `null`, and an [ArgumentError] naming the parameter
/// [name] otherwise.
///
/// [ownKinds] is the engine's complete set of owned kinds (both table-backed
/// and outbox-only). An engine sends its own kinds only: another engine on the
/// same database queues its operations in the same outbox; taken by this one
/// they went out with the wrong transport (QA N17).
@internal
Set<String> ownKindsOf(
  Set<String> ownKinds,
  Set<String>? requested,
  String name,
) {
  if (requested == null) return ownKinds.toSet();
  final foreign = [
    for (final kind in requested)
      if (!ownKinds.contains(kind)) kind,
  ]..sort();
  if (foreign.isEmpty) return requested;
  final own = ownKinds.toList()..sort();
  throw ArgumentError.value(
    requested,
    name,
    'names ${foreign.length == 1 ? 'a kind' : 'kinds'} this engine has no '
    'table for: ${foreign.join(', ')}. It syncs '
    '${own.isEmpty ? 'nothing' : own.join(', ')}; another engine on the '
    'same database sends its own kinds',
  );
}
