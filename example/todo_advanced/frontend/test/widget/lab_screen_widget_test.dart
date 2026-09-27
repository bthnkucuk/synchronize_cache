@Tags(['widget'])
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:todo_advanced_frontend/database/database.dart';
import 'package:todo_advanced_frontend/repositories/note_repository.dart';
import 'package:todo_advanced_frontend/repositories/todo_repository.dart';
import 'package:todo_advanced_frontend/services/conflict_handler.dart';
import 'package:todo_advanced_frontend/services/lab_actions.dart';
import 'package:todo_advanced_frontend/services/sync_service.dart';
import 'package:todo_advanced_frontend/sync/note_sync.dart';
import 'package:todo_advanced_frontend/sync/todo_sync.dart';
import 'package:todo_advanced_frontend/ui/screens/lab_screen.dart';
import 'package:todo_advanced_frontend/ui/widgets/experiment_card.dart';

import '../helpers/test_database.dart';

/// The Sync lab's ARMED badges show what the server has armed for this user
/// — `GET /simulate/state` — and not what the screen remembers asking for.
void main() {
  late AppDatabase db;
  late ConflictHandler conflicts;
  late SyncService sync;

  /// What the fake server has armed for the user, and what it was asked.
  late Map<String, Object?> armed;
  late List<http.Request> requests;

  setUp(() {
    db = createTestDatabase();
    conflicts = ConflictHandler();
    sync = SyncService(
      db: db,
      baseUrl: 'http://backend.test',
      conflictHandler: conflicts,
      todoSync: todoSyncTable(db),
      liveUpdates: false,
    );
    armed = {};
    requests = [];
  });

  tearDown(() async {
    sync.dispose();
    conflicts.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester) async {
    final actions = LabActions(
      backendUrl: 'http://backend.test',
      user: 'alice',
      client: MockClient((request) async {
        requests.add(request);
        // A `requests: 0` disarms, as on the real server.
        if (request.method == 'POST') {
          final hook = request.url.pathSegments.last;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          body['requests'] == 0 ? armed.remove(hook) : armed[hook] = body;
        }
        return http.Response(
          jsonEncode({'user': 'alice', 'armed': armed}),
          200,
        );
      }),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<TodoRepository>.value(
            value: TodoRepository(db, todoSyncTable(db)),
          ),
          Provider<NoteRepository>.value(
            value: NoteRepository(db, noteSyncTable(db)),
          ),
          Provider<LabActions>.value(value: actions),
          ChangeNotifierProvider<SyncService>.value(value: sync),
          ChangeNotifierProvider<ConflictHandler>.value(value: conflicts),
        ],
        child: const MaterialApp(home: LabScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder card(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(ExperimentCard),
  );

  Finder inCard(String title, String text) =>
      find.descendant(of: card(title), matching: find.text(text));

  /// Scrolls the card [title] fully into view: the list builds its cards
  /// only as they scroll in.
  Future<void> showCard(WidgetTester tester, String title) async {
    await tester.scrollUntilVisible(
      find.text(title),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(card(title));
    await tester.pumpAndSettle();
  }

  testWidgets('a failure armed elsewhere — another tab of the same user — '
      'shows as armed here', (tester) async {
    armed = {
      'fail_writes': {'status': 401, 'requests': 6},
    };

    await open(tester);

    await showCard(tester, 'Sign-in expired (401)');
    expect(inCard('Sign-in expired (401)', 'ARMED'), findsOneWidget);
    expect(inCard('Sign-in expired (401)', 'Disarm'), findsOneWidget);

    await showCard(tester, 'Server down (503)');
    expect(card('Server down (503)'), findsOneWidget);
    expect(inCard('Server down (503)', 'ARMED'), findsNothing);
  });

  testWidgets('Disarm on the slow server disarms the delay', (tester) async {
    armed = {
      'delay': {'milliseconds': 6000, 'requests': 1, 'target': 'api'},
    };
    await open(tester);
    await showCard(tester, 'Slow server');
    expect(inCard('Slow server', 'ARMED'), findsOneWidget);

    await tester.tap(inCard('Slow server', 'Disarm'));
    await tester.pumpAndSettle();

    final disarm = requests.lastWhere((request) => request.method == 'POST');
    expect(disarm.url.path, '/simulate/delay');
    expect(jsonDecode(disarm.body), {'milliseconds': 0, 'requests': 0});
    expect(inCard('Slow server', 'ARMED'), findsNothing);
  });
}
