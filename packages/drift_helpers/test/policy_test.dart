import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// Rules about the package as a whole rather than one converter.
void main() {
  late Directory lib;

  setUpAll(() async {
    final barrel = await Isolate.resolvePackageUri(
      Uri.parse('package:drift_helpers/drift_helpers.dart'),
    );
    lib = File.fromUri(barrel!).parent;
  });

  /// The names of the Dart files under lib/ in which [pattern] matches.
  List<String> dartFilesWith(RegExp pattern) => [
    for (final file in lib.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart') &&
          pattern.hasMatch(file.readAsStringSync()))
        file.uri.pathSegments.last,
  ];

  // Data a converter will not read is reported by throwing, to whoever reads
  // the row: for a pull, the sync engine, which skips the row and reports it.
  // The log lines this replaced reported nothing on the web, where
  // dart:developer's `log` does nothing, and elsewhere they carried the
  // column's content (K2-39).
  test('lib/ never imports dart:developer: converters throw, they do not '
      'log', () {
    final import = RegExp(r'''import\s+['"]dart:developer['"]''');
    expect(dartFilesWith(import), isEmpty);
  });

  // A converter is a const value that drift_dev stores in a static field of
  // the generated table; state of its own would be global state, and
  // `StringListConverter.jsonConverter` was reassignable from anywhere (DH-7).
  test('no converter has a static member', () {
    final member = RegExp(r'^\s*static\s', multiLine: true);
    expect(dartFilesWith(member), isEmpty);
  });
}
