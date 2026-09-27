import 'package:drift/drift.dart';
import 'package:meta/meta.dart';

/// One SQL statement, with what has to be bound to it — for what drift's
/// query builder cannot say: FTS5 functions, window functions, and a plan
/// the query planner has to be steered into.
@internal
typedef Statement = ({String sql, List<Variable<Object>> variables});
