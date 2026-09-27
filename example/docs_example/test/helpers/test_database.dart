import 'package:docs_example/database/database.dart';
import 'package:drift/native.dart';

/// A user's database, in memory: a native SQLite, so not on the web.
AppDatabase createTestDatabase() => AppDatabase(NativeDatabase.memory());
