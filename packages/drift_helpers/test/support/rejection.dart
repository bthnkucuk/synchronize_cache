import 'dart:convert';

import 'package:test/test.dart';

/// The [FormatException] a converter throws for data it will not read.
///
/// Its message starts with the [converter]'s name and mentions each of
/// [mentions]. It never repeats the rejected content: `source` is null, so
/// `toString()` prints no excerpt, and none of [never] is in it (K2-39).
Matcher isRejection(
  String converter, {
  List<String> mentions = const [],
  List<String> never = const [],
}) => isA<FormatException>()
    .having((e) => e.source, 'source', isNull)
    .having(
      (e) => e.toString(),
      'toString()',
      allOf([
        startsWith('FormatException: $converter: '),
        for (final m in mentions) contains(m),
        for (final n in never) isNot(contains(n)),
      ]),
    );

/// A call that throws an [isRejection].
Matcher throwsRejection(
  String converter, {
  List<String> mentions = const [],
  List<String> never = const [],
}) => throwsA(isRejection(converter, mentions: mentions, never: never));

/// The JSON document [text] is rejected with one and the same message whether
/// it arrives as a stored column (`fromSql(text)`) or decoded, the way a pull
/// hands it to the data class (`fromJson(jsonDecode(text))`).
void expectRejectedAlike(
  String converter,
  String text, {
  required Object? Function(String) fromSql,
  required Object? Function(Object?) fromJson,
  List<String> mentions = const [],
}) {
  FormatException rejectionOf(void Function() call) {
    try {
      call();
    } on FormatException catch (e) {
      return e;
    }
    fail('$converter accepted $text');
  }

  final fromSqlError = rejectionOf(() => fromSql(text));
  final fromJsonError = rejectionOf(() => fromJson(jsonDecode(text)));
  expect(
    fromSqlError,
    isRejection(converter, mentions: mentions),
    reason: text,
  );
  expect(fromJsonError.message, fromSqlError.message, reason: text);
}
