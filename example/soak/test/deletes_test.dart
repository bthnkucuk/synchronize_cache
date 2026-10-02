import 'dart:math' as math;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:soak/src/device/device_database.dart';
import 'package:soak/src/device/kinds.dart';
import 'package:soak/src/orchestrator/api.dart';
import 'package:soak/src/orchestrator/many_kinds_server.dart';
import 'package:test/test.dart';

/// A device of the soak, without the soak around it: its database (drift's
/// own data classes, as the quick start's tables), an engine with the demo's
/// conflict strategy, and its writer.
typedef _Device = ({
  DeviceDatabase db,
  SyncEngine<DeviceDatabase> engine,
  SyncWriter<DeviceDatabase> writer,
});

const _todos = TodoKind();

void main() {
  // Three devices' databases in one process, on purpose.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  // What the soak's deletes run met by chance, once in ten minutes, made to
  // happen at once (F8 of the soak round, 2026-10-02): a device deletes a
  // todo while another edits it; the edit meets the delete on the server,
  // and the merge keeps the edit — the server has the row live again. Every
  // device must then show it live: the one that deleted it, and one that had
  // only pulled the delete. Both kept it deleted, for good, while a server
  // row could not clear a column.
  test('a todo an edit brought back is live again on every device', () async {
    final server = await ManyKindsServer.start();
    addTearDown(server.close);
    final api = BackendApi(base: server.baseUrl, user: 'soak-deletes');
    addTearDown(api.close);
    final token = await api.token();
    final now = DateTime.utc(2026, 10, 2, 12);

    _Device device() {
      final db = DeviceDatabase(NativeDatabase.memory());
      final engine = SyncEngine<DeviceDatabase>(
        db: db,
        transport: RestTransport(
          base: server.baseUrl,
          token: () async => 'Bearer $token',
        ),
        tables: [_todos.syncTable(db)],
        config: const SyncConfig(
          conflictStrategy: ConflictStrategy.autoPreserve,
        ),
      );
      addTearDown(() async {
        engine.dispose();
        await db.close();
      });
      return (db: db, engine: engine, writer: db.syncWriter());
    }

    final (d1, d2, d3) = (device(), device(), device());

    // D1 writes a todo; everyone has it.
    await _todos.createAndEnqueue(
      d1.writer,
      d1.db,
      id: 'todo-1',
      user: 'soak-deletes',
      device: 'D1',
      n: 1,
      now: now,
      random: math.Random(1),
    );
    for (final d in [d1, d2, d3]) {
      await d.engine.sync();
    }

    // D1 deletes it, and D3 pulls the delete.
    expect(
      await _todos.deleteRandomAndEnqueue(
        d1.writer,
        d1.db,
        now: now,
        random: math.Random(1),
      ),
      isTrue,
    );
    await d1.engine.sync();
    await d3.engine.sync();
    expect((await _todos.counts(d3.db)).live, 0, reason: 'D3 saw the delete');

    // D2 had not synced: it edits the todo it still shows, and its edit
    // meets the delete on the server.
    expect(
      await _todos.editRandomAndEnqueue(
        d2.writer,
        d2.db,
        device: 'D2',
        n: 1,
        now: now,
        random: math.Random(1),
      ),
      isTrue,
    );
    await d2.engine.sync();

    // The merge kept the edit: the server has the todo live again.
    final onServer = await api.canonical(_todos);
    expect(onServer.live.keys, ['todo-1']);

    for (final d in [d1, d2, d3]) {
      await d.engine.sync();
    }
    for (final (name, d) in [('D1', d1), ('D2', d2), ('D3', d3)]) {
      expect(
        await _todos.canonicalRows(d.db),
        onServer.live,
        reason: '$name holds what the server holds',
      );
    }
  });
}
