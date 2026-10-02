import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// What `sqlite_test.dart` left behind when the app was killed, for
/// `sqlite_relaunch_test.dart` to find again: a file beside the databases,
/// in the app's Documents. It goes with the app when the app is uninstalled
/// — which `flutter test` does after each file unless told
/// `--no-uninstall` — and then there is nothing to find.
final class KillMarker {
  new({
    required this.user,
    required this.tagPrefix,
    required this.tags,
    required this.queuedTodo,
    required this.queuedTitle,
  });

  /// Whose database it is.
  final String user;

  /// The tags pulled before the kill: `<prefix>1` … `<prefix><tags>`.
  final String tagPrefix;
  final int tags;

  /// The todo written on the device and not sent before the kill.
  final String queuedTodo;
  final String queuedTitle;

  static Future<File> _file() async => File(
    '${(await getApplicationDocumentsDirectory()).path}/relaunch_marker.json',
  );

  /// Writes it down, at once and for good.
  Future<void> write() async => (await _file()).writeAsStringSync(
    jsonEncode({
      'user': user,
      'tagPrefix': tagPrefix,
      'tags': tags,
      'queuedTodo': queuedTodo,
      'queuedTitle': queuedTitle,
    }),
    flush: true,
  );

  /// What the last run left, or `null` when it left nothing here.
  static Future<KillMarker?> read() async {
    final file = await _file();
    if (!file.existsSync()) return null;
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return KillMarker(
      user: json['user']! as String,
      tagPrefix: json['tagPrefix']! as String,
      tags: json['tags']! as int,
      queuedTodo: json['queuedTodo']! as String,
      queuedTitle: json['queuedTitle']! as String,
    );
  }

  /// Found, and checked: the next run starts from nothing.
  static Future<void> clear() async {
    final file = await _file();
    if (file.existsSync()) file.deleteSync();
  }
}
