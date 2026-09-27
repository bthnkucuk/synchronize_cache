import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../database/database.dart';
import '../repositories/note_repository.dart';
import '../repositories/settings_repository.dart';
import '../repositories/todo_repository.dart';
import '../search/app_search.dart';
import '../search/search_lab_runner.dart';
import '../services/conflict_handler.dart';
import '../services/lab_actions.dart';
import '../services/sync_service.dart';
import '../session/session.dart';

/// Hands the parts of one [Session] to the screens below.
///
/// The screens ask for a `TodoRepository` or a `SyncService` and never for a
/// user: they work on whichever session is above them. A switch of user
/// builds a new scope — keyed by the session — so every screen is built
/// again for the new user, and nothing of the old one's state survives.
///
/// The session owns its parts and closes them; the providers here only
/// pass them on, which is why every one of them is a `.value` provider.
class SessionScope extends StatelessWidget {
  const SessionScope({super.key, required this.session, required this.child});

  final Session session;
  final Widget child;

  @override
  Widget build(BuildContext context) => MultiProvider(
    providers: [
      Provider<Session>.value(value: session),
      Provider<AppDatabase>.value(value: session.db),
      Provider<TodoRepository>.value(value: session.todos),
      Provider<NoteRepository>.value(value: session.notes),
      Provider<SettingsRepository>.value(value: session.settings),
      Provider<AppSearch>.value(value: session.search),
      Provider<LabActions>.value(value: session.labActions),
      ChangeNotifierProvider<SearchLabRunner>.value(value: session.labRunner),
      ChangeNotifierProvider<ConflictHandler>.value(value: session.conflicts),
      ChangeNotifierProvider<SyncService>.value(value: session.sync),
    ],
    child: child,
  );
}
