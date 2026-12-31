import 'dart:convert';

/// FNV-1a (32-bit) hash of [bytes], formatted as 8 lowercase hex digits.
///
/// Stable across runs, platforms, and Dart versions (unlike `String.hashCode`).
/// The multiplication by the FNV prime (`2^24 + 403`) is split in two so it
/// stays exact on the web, where integers are IEEE-754 doubles.
String fnv1a32Hex(List<int> bytes) {
  var hash = 0x811c9dc5;
  for (final byte in bytes) {
    hash ^= byte;
    hash = (((hash << 24) & 0xffffffff) + hash * 403) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// FNV-1a (32-bit) fingerprint of [value] encoded as UTF-8 JSON (8 hex digits).
String fnv1a32JsonHex(Object? value) {
  String text;
  try {
    text = jsonEncode(value, toEncodable: (object) => '$object');
  } on Object {
    text = '$value';
  }
  return fnv1a32Hex(utf8.encode(text));
}
