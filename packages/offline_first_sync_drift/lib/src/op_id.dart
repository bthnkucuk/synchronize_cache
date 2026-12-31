import 'package:uuid/uuid.dart';

/// Generator for idempotency operation ids.
abstract final class OpId {
  static const Uuid _uuid = Uuid();

  /// Generate a UUID v4 string.
  static String v4() => _uuid.v4();
}
