import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Writes [content] to `<documents>/<name>` and returns the file's path.
Future<String> saveLogFile(
  String name,
  String content, {
  required String mimeType,
}) async {
  final directory = await getApplicationDocumentsDirectory();
  final file = File('${directory.path}/$name');
  await file.writeAsString(content);
  return file.path;
}
