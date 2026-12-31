// RestTransport + SyncEngine integration checks for requestTimeout and
// database owner enforcement.
import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

import 'e2e/helpers/test_database.dart';

void main() {
  test('RestTransport requestTimeout bounds SyncEngine sync calls', () async {
    final db = TestDatabase();
    addTearDown(db.close);
    final transport = RestTransport(
      base: Uri.parse('https://api.example.com'),
      token: () async => 'Bearer test-token',
      // Takes every request and never answers it.
      client: MockClient((_) => Completer<http.Response>().future),
      maxRetries: 0,
      requestTimeout: const Duration(milliseconds: 40),
    );
    addTearDown(transport.close);
    final engine = SyncEngine(
      db: db,
      transport: transport,
      tables: [
        SyncableTable<TestEntity>(
          kind: 'test_entity',
          table: db.testEntities,
          fromJson: TestEntity.fromJson,
          toJson: (item) => item.toJson(),
          toInsertable: (item) => item.toInsertable(),
        ),
      ],
    );
    addTearDown(engine.dispose);

    // Bounded by the default 30 s instead, the pull outlives the guard.
    await expectLater(
      engine.sync().timeout(const Duration(seconds: 5)),
      throwsA(isA<SyncException>()),
    );
  });

  test('SyncEngine with RestTransport names the owner it is given, and refuses '
      'a database another user claimed', () async {
    final db = TestDatabase();
    addTearDown(db.close);
    var requests = 0;
    SyncEngine<TestDatabase> engineFor(String owner) {
      final transport = RestTransport(
        base: Uri.parse('https://api.example.com'),
        token: () async => 'Bearer $owner',
        client: MockClient((_) async {
          requests++;
          return http.Response('{"items": []}', 200);
        }),
      );
      addTearDown(transport.close);
      final engine = SyncEngine(
        db: db,
        transport: transport,
        tables: [
          SyncableTable<TestEntity>(
            kind: 'test_entity',
            table: db.testEntities,
            fromJson: TestEntity.fromJson,
            toJson: (item) => item.toJson(),
            toInsertable: (item) => item.toInsertable(),
          ),
        ],
        owner: owner,
      );
      addTearDown(engine.dispose);
      return engine;
    }

    final alice = engineFor('alice');
    expect(alice.owner, 'alice');
    await alice.sync();
    final sent = requests;

    await expectLater(
      engineFor('bob').sync(),
      throwsA(isA<DatabaseOwnerException>()),
    );
    expect(requests, sent, reason: 'bob\'s engine asked the server nothing');
  });
}
