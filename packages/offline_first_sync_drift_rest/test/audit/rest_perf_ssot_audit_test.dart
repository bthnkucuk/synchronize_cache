// Deterministic concurrency, fused UTF-8/JSON decoding, SSOT, and
// modular-boundary regression suite for `offline_first_sync_drift_rest`
// (SC-10..SC-12).
//
// Guards all verified invariants with zero wall-clock timing flakiness.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:offline_first_sync_drift_rest/offline_first_sync_drift_rest.dart';
import 'package:test/test.dart';

import '../e2e/helpers/test_database.dart';

final _baseUri = Uri.parse('https://api.example.com/v1');
final _epoch = DateTime.utc(2026, 5, 1, 12);

UpsertOp _upsert(String id) => UpsertOp(
  opId: 'op-$id',
  kind: 'todos',
  id: id,
  localTimestamp: _epoch,
  payloadJson: {
    'id': id,
    'name': 'Todo $id',
    'updated_at': _epoch.toIso8601String(),
  },
);

Future<void> _flushMicrotasks() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

String _restPackageRoot() {
  final current = Directory.current.path;
  if (File('$current/lib/offline_first_sync_drift_rest.dart').existsSync()) {
    return current;
  }
  return '$current/packages/offline_first_sync_drift_rest';
}

String _corePackageRoot() {
  final restRoot = _restPackageRoot();
  return '${Directory(restRoot).parent.path}/offline_first_sync_drift';
}

List<File> _libDartFiles(String packageRoot) => Directory('$packageRoot/lib')
    .listSync(recursive: true)
    .whereType<File>()
    .where(
      (f) =>
          f.path.endsWith('.dart') &&
          !f.path.endsWith('.drift.dart') &&
          !f.path.endsWith('.g.dart'),
    )
    .toList();

int _countCodeLines(File file) {
  var count = 0;
  var inBlockComment = false;
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (inBlockComment) {
      if (trimmed.contains('*/')) inBlockComment = false;
      continue;
    }
    if (trimmed.startsWith('//')) continue;
    if (trimmed.startsWith('/*')) {
      if (!trimmed.contains('*/')) inBlockComment = true;
      continue;
    }
    count++;
  }
  return count;
}

void main() {
  group('SC-10: RestTransport wave-barrier concurrency stalls', () {
    test('SC-10a: push(pushConcurrency: 2) starts op #3 as soon as op #2 '
        'completes while op #1 is still in flight', () async {
      final startedIds = <String>[];
      final gates = <String, Completer<http.Response>>{};
      var draining = false;

      http.Response okRow(String id) => http.Response.bytes(
        utf8.encode(
          jsonEncode({'id': id, 'updated_at': _epoch.toIso8601String()}),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

      final client = MockClient((request) async {
        final id = request.url.pathSegments.last;
        startedIds.add(id);
        if (draining) return okRow(id);
        final gate = gates.putIfAbsent(id, Completer<http.Response>.new);
        return gate.future;
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: _baseUri,
        token: () => 'Bearer ok',
        client: client,
        pushConcurrency: 2,
        maxRetries: 0,
      );
      addTearDown(transport.close);

      final pushFuture = transport.push([
        _upsert('1'),
        _upsert('2'),
        _upsert('3'),
        _upsert('4'),
      ]);
      await _flushMicrotasks();

      expect(startedIds, ['1', '2']);

      // Complete op #2 while op #1 remains in flight: a sliding concurrency
      // pool of 2 must immediately launch op #3 into the freed slot.
      gates['2']!.complete(okRow('2'));
      await _flushMicrotasks();

      try {
        expect(
          startedIds,
          contains('3'),
          reason:
              'Slot 2 freed when op #2 finished, yet op #3 never started '
              'because RestTransport.push awaits a lockstep Future.wait '
              'wave barrier on op #1 (started: $startedIds).',
        );
      } finally {
        draining = true;
        for (final entry in gates.entries) {
          if (!entry.value.isCompleted) {
            entry.value.complete(okRow(entry.key));
          }
        }
        await pushFuture;
      }
    });

    test('SC-10b: _pushBatch(pushConcurrency: 2) starts chunk #3 as soon as '
        'chunk #2 completes while chunk #1 is still in flight', () async {
      final startedChunks = <String>[];
      final gates = <String, Completer<http.Response>>{};
      var draining = false;

      http.Response okBatch(String opId) => http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'results': [
              {'opId': opId, 'statusCode': 200},
            ],
          }),
        ),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

      final client = MockClient((request) async {
        final body =
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, Object?>;
        final ops = (body['ops']! as List<Object?>)
            .cast<Map<String, Object?>>();
        final opId = ops.single['opId']! as String;
        startedChunks.add(opId);
        if (draining) return okBatch(opId);
        final gate = gates.putIfAbsent(opId, Completer<http.Response>.new);
        return gate.future;
      });
      addTearDown(client.close);

      final transport = RestTransport(
        base: _baseUri,
        token: () => 'Bearer ok',
        client: client,
        enableBatch: true,
        batchSize: 1,
        pushConcurrency: 2,
        maxRetries: 0,
      );
      addTearDown(transport.close);

      final pushFuture = transport.push([
        _upsert('1'),
        _upsert('2'),
        _upsert('3'),
        _upsert('4'),
      ]);
      await _flushMicrotasks();

      expect(startedChunks, ['op-1', 'op-2']);

      gates['op-2']!.complete(okBatch('op-2'));
      await _flushMicrotasks();

      try {
        expect(
          startedChunks,
          contains('op-3'),
          reason:
              'Batch concurrency slot freed when chunk #2 finished, yet '
              'chunk #3 stalled behind chunk #1 in a lockstep wave barrier '
              '(started chunks: $startedChunks).',
        );
      } finally {
        draining = true;
        for (final entry in gates.entries) {
          if (!entry.value.isCompleted) {
            entry.value.complete(okBatch(entry.key));
          }
        }
        await pushFuture;
      }
    });
  });

  group('SC-11: RestTransport res.body Latin-1 UTF-8 corruption & unfused JSON decode', () {
    test(
      'SC-11a: JSON labelled text/html, without Content-Type, with UTF-8 BOM, '
      'or in 409/batch decodes UTF-8 directly while honoring explicit '
      'charset=iso-8859-1',
      () async {
        const expectedName = 'İstanbul Café 🚀';
        final rowBytes = utf8.encode(
          jsonEncode({
            'id': 'e1',
            'name': expectedName,
            'updated_at': _epoch.toIso8601String(),
          }),
        );
        final pageBytes = utf8.encode(
          jsonEncode({
            'items': [
              {
                'id': 'e1',
                'name': expectedName,
                'updated_at': _epoch.toIso8601String(),
              },
            ],
          }),
        );
        final batchBytes = utf8.encode(
          jsonEncode({
            'results': [
              {
                'opId': 'op-e1',
                'statusCode': 200,
                'data': {
                  'id': 'e1',
                  'name': expectedName,
                  'updated_at': _epoch.toIso8601String(),
                },
              },
            ],
          }),
        );
        final bomPageBytes = <int>[0xEF, 0xBB, 0xBF, ...pageBytes];
        final bomRowBytes = <int>[0xEF, 0xBB, 0xBF, ...rowBytes];
        final latin1PageBytes = latin1.encode(
          jsonEncode({
            'items': [
              {
                'id': 'e1',
                'name': 'Café',
                'updated_at': _epoch.toIso8601String(),
              },
            ],
          }),
        );

        // RestTransport explicitly documents JSON labelled `text/html` (e.g.
        // PHP `echo json_encode`, Django `HttpResponse`) as valid API JSON.
        const textHtmlHeaders = {'content-type': 'text/html'};

        final client = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/todos_omitted')) {
            return http.Response.bytes(pageBytes, 200);
          }
          if (path.endsWith('/todos_bom')) {
            return http.Response.bytes(
              bomPageBytes,
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            );
          }
          if (path.endsWith('/todos_bom/e1')) {
            return http.Response.bytes(
              bomRowBytes,
              200,
              headers: textHtmlHeaders,
            );
          }
          if (path.endsWith('/todos_latin1')) {
            return http.Response.bytes(
              latin1PageBytes,
              200,
              headers: const {
                'content-type': 'application/json; charset=iso-8859-1',
              },
            );
          }
          if (path.endsWith('/todos_conflict/e1')) {
            return http.Response.bytes(rowBytes, 409, headers: textHtmlHeaders);
          }
          if (path.endsWith('/batch')) {
            return http.Response.bytes(
              batchBytes,
              200,
              headers: textHtmlHeaders,
            );
          }
          if (request.method == 'GET' && path.endsWith('/todos')) {
            return http.Response.bytes(
              pageBytes,
              200,
              headers: textHtmlHeaders,
            );
          }
          return http.Response.bytes(rowBytes, 200, headers: textHtmlHeaders);
        });
        addTearDown(client.close);

        final transport = RestTransport(
          base: _baseUri,
          token: () => 'Bearer ok',
          client: client,
          maxRetries: 0,
        );
        addTearDown(transport.close);

        final page = await transport.pull(
          kind: 'todos',
          updatedSince: _epoch,
          pageSize: 10,
        );
        expect(
          page.items.single['name'],
          expectedName,
          reason:
              'RestTransport.pull decodes res.body (which falls back to '
              'Latin-1 when Content-Type is text/html or omitted) instead of '
              'fused UTF-8 JSON decoding directly on res.bodyBytes.',
        );

        final omittedPage = await transport.pull(
          kind: 'todos_omitted',
          updatedSince: _epoch,
          pageSize: 10,
        );
        expect(
          omittedPage.items.single['name'],
          expectedName,
          reason: 'Omitted Content-Type header suffers Latin-1 mojibake.',
        );

        final pushRes = await transport.push([_upsert('e1')]);
        final pushedRow =
            (pushRes.results.single.result as PushSuccess).serverData;
        expect(
          pushedRow?['name'],
          expectedName,
          reason: 'RestTransport._successBody suffers Latin-1 mojibake.',
        );

        final fetched = await transport.fetch(kind: 'todos', id: 'e1');
        expect(
          (fetched as FetchSuccess).data['name'],
          expectedName,
          reason: 'RestTransport.fetch suffers Latin-1 mojibake.',
        );

        final conflictRes = await transport.push([
          UpsertOp(
            opId: 'op-c1',
            kind: 'todos_conflict',
            id: 'e1',
            localTimestamp: _epoch,
            payloadJson: {
              'id': 'e1',
              'name': 'Local',
              'updated_at': _epoch.toIso8601String(),
            },
          ),
        ]);
        final conflictRow =
            (conflictRes.results.single.result as PushConflict).serverData;
        expect(
          conflictRow['name'],
          expectedName,
          reason: '409 conflict response without charset suffers mojibake.',
        );

        final batchTransport = RestTransport(
          base: _baseUri,
          token: () => 'Bearer ok',
          client: client,
          enableBatch: true,
          maxRetries: 0,
        );
        addTearDown(batchTransport.close);
        final batchRes = await batchTransport.push([_upsert('e1')]);
        final batchRow =
            (batchRes.results.single.result as PushSuccess).serverData;
        expect(
          batchRow?['name'],
          expectedName,
          reason: 'Batch response without charset suffers mojibake.',
        );

        final bomPage = await transport.pull(
          kind: 'todos_bom',
          updatedSince: _epoch,
          pageSize: 10,
        );
        expect(bomPage.items.single['name'], expectedName);

        final bomFetched = await transport.fetch(kind: 'todos_bom', id: 'e1');
        expect((bomFetched as FetchSuccess).data['name'], expectedName);

        final latin1Page = await transport.pull(
          kind: 'todos_latin1',
          updatedSince: _epoch,
          pageSize: 10,
        );
        expect(
          latin1Page.items.single['name'],
          'Café',
          reason: 'Explicit charset=iso-8859-1 must remain supported.',
        );
      },
    );

    test(
      'SC-11b: RestTransport uses a single fused UTF-8 JSON decoder on '
      'bodyBytes instead of 5 separate res.body + jsonDecode allocations',
      () {
        final restFiles = _libDartFiles(_restPackageRoot());
        var unfusedDecodes = 0;
        var usesFusedDecoder = false;
        for (final file in restFiles) {
          final src = file.readAsStringSync();
          unfusedDecodes += RegExp(r'jsonDecode\(\s*(?:res\.body|text)\b')
              .allMatches(src)
              .length;
          if (src.contains('utf8.decoder.fuse(json.decoder)') ||
              src.contains('json.fuse(utf8)')) {
            usesFusedDecoder = true;
          }
        }

        expect(
          unfusedDecodes,
          0,
          reason:
              'RestTransport already uses fused JsonUtf8Encoder on upload, '
              'but allocates full intermediate res.body Strings + jsonDecode '
              'at $unfusedDecodes separate sites (usesFusedDecoder='
              '$usesFusedDecoder).',
        );
        expect(usesFusedDecoder, isTrue);
      },
    );
  });

  group(
    'SC-12: RestTransport God Object, FNV-1a duplication & factory drift',
    () {
      test(
        'SC-12a: rest_transport.dart stays within 950 non-comment code '
        'lines and neither core nor REST carries hand-rolled FNV-1a hashing',
        () {
          final restRoot = _restPackageRoot();
          final coreRoot = _corePackageRoot();
          final restFile = File('$restRoot/lib/src/rest_transport.dart');

          final codeLines = _countCodeLines(restFile);
          final restHasFnv = _libDartFiles(restRoot)
              .any((f) => f.readAsStringSync().contains('0x811c9dc5'));
          final coreHasFnv = _libDartFiles(coreRoot)
              .any((f) => f.readAsStringSync().contains('0x811c9dc5'));

          expect(
            codeLines,
            lessThanOrEqualTo(950),
            reason:
                'rest_transport.dart is a $codeLines-code-line God Object '
                '(target <= 950) tangling HTTP streaming/watchdog, '
                'retry/redirect/gzip, 401 token renewal, URL resolution, '
                'batch chunking, and response parsing '
                '(restHasFnv=$restHasFnv, coreHasFnv=$coreHasFnv).',
          );
          expect(
            restHasFnv || coreHasFnv,
            isFalse,
            reason:
                'Hand-rolled FNV-1a (0x811c9dc5) should be replaced with '
                'package:crypto sha256 (restHasFnv=$restHasFnv, '
                'coreHasFnv=$coreHasFnv).',
          );
        },
      );

      test(
        'SC-12b: leaking createRestSyncEngine wrapper is deleted and '
        'RestTransport enforces maxResponseBytes directly in SyncEngine',
        () async {
          final restRoot = _restPackageRoot();
          expect(
            File('$restRoot/lib/src/rest_sync_engine.dart').existsSync(),
            isFalse,
            reason:
                'createRestSyncEngine was a leaking 24-param factory wrapper; '
                'callers compose RestTransport + SyncEngine directly.',
          );

          final db = TestDatabase();
          addTearDown(db.close);
          final client = MockClient(
            (_) async => http.Response(
              '{"items":[{"id":"1","name":"too large for 16 bytes"}]}',
              200,
              headers: const {
                'content-type': 'application/json; charset=utf-8',
              },
            ),
          );
          addTearDown(client.close);

          final transport = RestTransport(
            base: _baseUri,
            token: () async => 'Bearer ok',
            client: client,
            maxRetries: 0,
            maxResponseBytes: 16,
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

          await expectLater(
            engine.sync(pushKinds: const {}),
            throwsA(
              isA<TransportException>().having(
                (e) => e.message,
                'message',
                contains('maxResponseBytes'),
              ),
            ),
          );
        },
      );
    },
  );
}
