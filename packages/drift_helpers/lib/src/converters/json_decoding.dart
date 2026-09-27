// What the converters share: they read JSON of one shape and nothing else,
// and they say so by throwing, never by guessing. A converter that turns bad
// data into something plausible hides it from the sync engine, which reports
// a pulled row it cannot read and skips it, and the guess then goes back to
// the server with the next push.
//
// Every rejection is a FormatException whose message starts with the
// converter's name and names the Dart type it found instead. None of them
// repeats the rejected content: a column can hold anything, a token included,
// and the message ends up in logs and in the sync engine's error events.

import 'dart:convert' show jsonDecode;

/// Decodes the stored [text] of a column that [converter] maps.
Object? decodeStoredJson(String text, String converter) {
  try {
    return jsonDecode(text);
  } on FormatException catch (e) {
    // Not rethrown as it is: its `source` is the column's text, and on the
    // web its message is the JavaScript engine's, which quotes the text.
    throw FormatException(
      '$converter: the stored text is not valid JSON',
      null,
      e.offset,
    );
  }
}

/// [json] as a JSON object, or a rejection by [converter].
///
/// [element] is the index of [json] in the array being read, if any.
Map<String, Object?> expectJsonObject(
  Object? json,
  String converter, {
  int? element,
}) {
  if (json is Map<String, Object?>) return json;
  if (json is Map) {
    // A JSON object all the same, typed loosely by whoever built it: copied,
    // since a Map<String, Object?> is what the caller has to return.
    for (final key in json.keys) {
      if (key is! String) {
        throw rejection(
          converter,
          'a JSON object',
          '${json.runtimeType} with a ${key.runtimeType} key',
          element: element,
        );
      }
    }
    return Map<String, Object?>.from(json);
  }
  throw rejection(
    converter,
    'a JSON object',
    '${json.runtimeType}',
    element: element,
  );
}

/// [json] as a JSON array, or a rejection by [converter].
List<Object?> expectJsonArray(Object? json, String converter) {
  if (json is List) return json;
  throw rejection(converter, 'a JSON array', '${json.runtimeType}');
}

/// The exception [converter] throws when it [expected] one thing and [found]
/// another, at index [element] of an array or for the whole value.
FormatException rejection(
  String converter,
  String expected,
  String found, {
  int? element,
}) => FormatException(
  '$converter: ${element == null ? '' : 'element $element: '}'
  'expected $expected, got $found',
);
