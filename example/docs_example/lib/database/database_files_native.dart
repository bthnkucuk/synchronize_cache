import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Deletes the database [name] as `driftDatabase(name:)` stores it natively:
/// `<documents>/<name>.sqlite`, with the journal files SQLite keeps beside
/// it. Nothing happens when there is none.
///
/// Must not be called while the database is open.
Future<void> deleteDatabaseNamed(String name) async {
  final directory = await getApplicationDocumentsDirectory();
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final file = File('${directory.path}/$name.sqlite$suffix');
    if (await file.exists()) await file.delete();
  }
}
