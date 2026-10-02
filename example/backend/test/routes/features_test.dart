import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/auth/user_directory.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/case_record_repository.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/change_hub.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/services/socket_io_feed.dart';

import '../../routes/_middleware.dart' as root_middleware;
import '../../routes/batch.dart' as batch_route;
import '../../routes/checklist_items/[id].dart' as items_id;
import '../../routes/checklists/[id].dart' as checklists_id;
import '../../routes/labels/[id].dart' as labels_id;
import '../../routes/readings/[id].dart' as readings_id;
import '../../routes/simulate/purge_tombstones.dart' as simulate_purge;
import '../../routes/simulate/seed.dart' as simulate_seed;
import '../../routes/simulate/throttle.dart' as simulate_throttle;

class _MockRequestContext extends Mock implements RequestContext {}

/// The kinds of the feature tables — `labels`, `checklists` and
/// `checklist_items`, `readings` — served like the cases' kinds; a
/// checklist's delete that tombstones its items; `POST /batch`, whose
/// operations are answered one by one; and `POST /simulate/throttle`, a
/// `429` with `Retry-After`.
void main() {
  late CaseRecords records;
  late TodoRepository todos;
  late NoteRepository notes;
  late SimulationService simulations;
  late _MockRequestContext context;

  setUp(() {
    records = CaseRecords();
    todos = TodoRepository();
    notes = NoteRepository();
    simulations = SimulationService(todos, notes, AttachmentStore(), records);
    context = _MockRequestContext();
    when(() => context.read<CaseRecords>()).thenReturn(records);
    when(() => context.read<TodoRepository>()).thenReturn(todos);
    when(() => context.read<NoteRepository>()).thenReturn(notes);
    when(() => context.read<SimulationService>()).thenReturn(simulations);
    when(() => context.read<AuthenticatedUser>())
        .thenReturn(const AuthenticatedUser('alice'));
    when(() => context.read<AuthenticatedUser?>())
        .thenReturn(const AuthenticatedUser('alice'));
  });

  Future<Map<String, dynamic>> json(Response response) async =>
      jsonDecode(await response.body()) as Map<String, dynamic>;

  Future<Response> send(
    Future<Response> Function(RequestContext context, String id) route,
    String method,
    String path,
    String id, {
    Object? body,
    Map<String, String> headers = const {},
  }) {
    when(() => context.request).thenReturn(
      Request(
        method,
        Uri.parse('http://localhost$path'),
        body: body == null ? null : jsonEncode(body),
        headers: headers,
      ),
    );
    return route(context, id);
  }

  Future<Response> post(
    Future<Response> Function(RequestContext context) route,
    String path,
    Object body, {
    Map<String, String> headers = const {},
  }) {
    when(() => context.request).thenReturn(
      Request.post(
        Uri.parse('http://localhost$path'),
        body: jsonEncode(body),
        headers: headers,
      ),
    );
    return route(context);
  }

  group('the feature kinds', () {
    test('a label is stored as it was sent, under the server\'s fields; one '
        'without a name is refused', () async {
      final stored = await send(
        labels_id.onRequest,
        'PUT',
        '/labels/l1',
        'l1',
        body: {'name': 'Urgent', 'colour': 'orange', 'note': ''},
        headers: {'X-Device-Id': 'A'},
      );
      expect(stored.statusCode, HttpStatus.ok);
      expect(await json(stored), containsPair('colour', 'orange'));
      expect((await json(stored))['device_id'], 'A');

      final refused = await send(
        labels_id.onRequest,
        'PUT',
        '/labels/l2',
        'l2',
        body: {'colour': 'lime'},
      );
      expect(refused.statusCode, HttpStatus.badRequest);
    });

    test('a checklist item needs its checklist and a place in it; a reading '
        'needs a number a sensor can read', () async {
      final item = await send(
        items_id.onRequest,
        'PUT',
        '/checklist_items/list-1:0',
        'list-1:0',
        body: {'title': 'Passport', 'checklist_id': 'list-1', 'position': 0},
      );
      expect(item.statusCode, HttpStatus.badRequest);
      expect((await json(item))['error'], contains('position'));

      for (final value in ['warm', 999]) {
        final reading = await send(
          readings_id.onRequest,
          'PUT',
          '/readings/r1',
          'r1',
          body: {'sensor': 'thermometer', 'value': value},
        );
        expect(reading.statusCode, HttpStatus.badRequest, reason: '$value');
      }
    });

    test(
      'an id with a character a path encodes is decoded: the item '
      'stored under /checklist_items/L1%3A1 is L1:1, and read back there',
      () async {
        final path = '/checklist_items/${Uri.encodeComponent('L1:1')}';
        expect(path, '/checklist_items/L1%3A1');
        final body = {'title': 'Bread', 'checklist_id': 'L1', 'position': 1};
        final stored = await send(
          items_id.onRequest,
          'PUT',
          path,
          'L1%3A1',
          body: body,
        );
        expect(stored.statusCode, HttpStatus.ok);
        expect((await json(stored))['id'], 'L1:1');
        expect(
          records['checklist_items']!.find('L1:1', userId: 'alice'),
          isNotNull,
        );

        final read = await send(items_id.onRequest, 'GET', path, 'L1%3A1');
        expect(read.statusCode, HttpStatus.ok);
        expect((await json(read))['title'], 'Bread');

        final malformed = await send(
          items_id.onRequest,
          'GET',
          '/checklist_items/%25zz',
          '%zz',
        );
        expect(malformed.statusCode, HttpStatus.badRequest);
      },
    );

    test('a checklist\'s delete tombstones its items, stamped with the '
        'device that deleted it; another checklist\'s items stay', () async {
      await send(
        checklists_id.onRequest,
        'PUT',
        '/checklists/list-1',
        'list-1',
        body: {'title': 'Packing'},
      );
      for (final (list, position) in [
        ('list-1', 1),
        ('list-1', 2),
        ('list-2', 1),
      ]) {
        final id = '$list:$position';
        await send(
          items_id.onRequest,
          'PUT',
          '/checklist_items/$id',
          id,
          body: {
            'title': 'Item $position',
            'checklist_id': list,
            'position': position,
          },
        );
      }

      final deleted = await send(
        checklists_id.onRequest,
        'DELETE',
        '/checklists/list-1',
        'list-1',
        headers: {'X-Device-Id': 'B', 'X-Force-Delete': 'true'},
      );

      expect(deleted.statusCode, HttpStatus.noContent);
      final items = records['checklist_items']!;
      for (final id in ['list-1:1', 'list-1:2']) {
        expect(items.get(id)!.deletedAt, isNotNull, reason: id);
        expect(items.get(id)!.deviceId, 'B', reason: id);
      }
      expect(items.get('list-2:1')!.deletedAt, isNull);
      // A pull with tombstones brings them.
      expect([
        for (final item in items.list(userId: 'alice', includeDeleted: true))
          if (item.deletedAt != null) item.id,
      ], unorderedEquals(['list-1:1', 'list-1:2']));
    });

    test('the seed writes checklist items numbered in their checklist, and '
        'readings with a number', () async {
      final items = await post(simulate_seed.onRequest, '/simulate/seed', {
        'kind': 'checklist_items',
        'count': 3,
        'prefix': 'item',
        'fields': {'checklist_id': 'list-9'},
      });
      expect(items.statusCode, HttpStatus.ok);
      expect(records['checklist_items']!.get('item-3')!.fields, {
        'checklist_id': 'list-9',
        'title': 'item 3',
        'position': 3,
      });

      final readings = await post(simulate_seed.onRequest, '/simulate/seed', {
        'kind': 'readings',
        'count': 2,
      });
      expect(readings.statusCode, HttpStatus.ok);
      expect(records['readings']!.get('seed-2')!.fields['value'], 2);
    });
  });

  test('/simulate/purge_tombstones forgets the caller\'s tombstones of the '
      'kind, and a pull no longer brings them', () async {
    for (final id in ['list-1', 'list-2']) {
      await send(
        checklists_id.onRequest,
        'PUT',
        '/checklists/$id',
        id,
        body: {'title': 'Packing'},
      );
    }
    await send(
      checklists_id.onRequest,
      'DELETE',
      '/checklists/list-1',
      'list-1',
      headers: {'X-Force-Delete': 'true'},
    );

    final purged = await post(
      simulate_purge.onRequest,
      '/simulate/purge_tombstones',
      {'kind': 'checklists'},
    );

    expect(purged.statusCode, HttpStatus.ok);
    expect((await json(purged))['purged'], {'checklists': 1});
    final checklists = records['checklists']!;
    expect(
      checklists.list(userId: 'alice', includeDeleted: true).map((r) => r.id),
      ['list-2'],
    );
    await send(
      checklists_id.onRequest,
      'DELETE',
      '/checklists/list-2',
      'list-2',
      headers: {'X-Force-Delete': 'true'},
    );
    final everyKind = await post(
      simulate_purge.onRequest,
      '/simulate/purge_tombstones',
      <String, Object?>{},
    );
    expect((await json(everyKind))['purged'], {
      'checklists': 1,
    }, reason: 'every kind, and only the ones that had any');

    final unknown = await post(
      simulate_purge.onRequest,
      '/simulate/purge_tombstones',
      {'kind': 'widgets'},
    );
    expect(unknown.statusCode, HttpStatus.notFound);
  });

  group('POST /batch', () {
    Map<String, Object?> upsert(
      String opId,
      String id, {
      double value = 21.5,
      String? base,
    }) => {
      'opId': opId,
      'kind': 'readings',
      'id': id,
      'type': 'upsert',
      'payload': {'id': id, 'sensor': 'thermometer', 'value': value},
      'baseUpdatedAt': ?base,
    };

    Future<List<Map<String, dynamic>>> results(Response response) async => [
      for (final result in (await json(response))['results'] as List)
        (result as Map).cast<String, dynamic>(),
    ];

    test('answers every operation on its own, in order: stored, a conflict '
        'with the server\'s record, a simulated refusal of the one it names, '
        'a record the checks refuse', () async {
      // r3 exists with a version the batch does not know.
      await send(
        readings_id.onRequest,
        'PUT',
        '/readings/r3',
        'r3',
        body: {'sensor': 'thermometer', 'value': 20},
      );
      simulations.failNextWrites(user: 'alice', status: 422, entityId: 'r2');

      final response = await post(
        batch_route.onRequest,
        '/batch',
        {
          'ops': [
            upsert('op-1', 'r1'),
            upsert('op-2', 'r2'),
            upsert('op-3', 'r3', base: '2020-01-01T00:00:00.000Z'),
            {
              'opId': 'op-4',
              'kind': 'readings',
              'id': 'r4',
              'type': 'upsert',
              'payload': {'sensor': 'thermometer'},
            },
          ],
        },
        headers: {'X-Device-Id': 'A'},
      );

      expect(response.statusCode, HttpStatus.ok);
      final answers = await results(response);
      expect(
        [for (final a in answers) a['opId']],
        ['op-1', 'op-2', 'op-3', 'op-4'],
      );
      expect([for (final a in answers) a['statusCode']], [200, 422, 409, 400]);
      expect(answers[0]['data'], containsPair('device_id', 'A'));
      expect(
        ((answers[2]['error'] as Map)['current'] as Map)['value'],
        20,
        reason: 'the server\'s record, for the client to settle against',
      );
      expect(records['readings']!.get('r1'), isNotNull);
      expect(records['readings']!.get('r2'), isNull);
    });

    test(
      'an operation sent again under the same opId is not applied twice',
      () async {
        final first = await post(batch_route.onRequest, '/batch', {
          'ops': [upsert('op-1', 'r1', value: 1)],
        });
        final version = (await results(first)).single['data']['updated_at'];
        final again = await post(batch_route.onRequest, '/batch', {
          'ops': [upsert('op-1', 'r1', value: 2)],
        });

        final answer = (await results(again)).single;
        expect(answer['statusCode'], 200);
        expect(answer['data']['updated_at'], version);
        expect(records['readings']!.get('r1')!.fields['value'], 1);
      },
    );

    test('a checklist deleted in a batch takes its items along', () async {
      await post(batch_route.onRequest, '/batch', {
        'ops': [
          {
            'opId': 'op-1',
            'kind': 'checklists',
            'id': 'list-1',
            'type': 'upsert',
            'payload': {'title': 'Packing'},
          },
          {
            'opId': 'op-2',
            'kind': 'checklist_items',
            'id': 'list-1:1',
            'type': 'upsert',
            'payload': {
              'title': 'Passport',
              'checklist_id': 'list-1',
              'position': 1,
            },
          },
        ],
      });

      final response = await post(batch_route.onRequest, '/batch', {
        'ops': [
          {
            'opId': 'op-3',
            'kind': 'checklists',
            'id': 'list-1',
            'type': 'delete',
          },
        ],
      });

      expect((await results(response)).single['statusCode'], 200);
      expect(records['checklist_items']!.get('list-1:1')!.deletedAt, isNotNull);
    });

    test(
      'todos and notes are batched like every other kind: stored with '
      'their own checks, a conflict with the record, a delete a tombstone '
      '— found by the conformance kit, whose batch checks run on todos',
      () async {
        final first = await post(
          batch_route.onRequest,
          '/batch',
          {
            'ops': [
              {
                'opId': 'op-1',
                'kind': 'todos',
                'id': 'todo-1',
                'type': 'upsert',
                'payload': {'id': 'todo-1', 'title': 'Batched', 'priority': 9},
              },
              {
                'opId': 'op-2',
                'kind': 'notes',
                'id': 'note-1',
                'type': 'upsert',
                'payload': {'id': 'note-1', 'title': 'Batched too'},
              },
              {
                'opId': 'op-3',
                'kind': 'todos',
                'id': 'todo-2',
                'type': 'upsert',
                'payload': {'id': 'todo-2'},
              },
            ],
          },
          headers: {'X-Device-Id': 'A'},
        );
        final answers = await results(first);
        expect([for (final a in answers) a['statusCode']], [200, 200, 400]);
        expect(answers[0]['data'], containsPair('priority', 5));
        expect(answers[0]['data'], containsPair('device_id', 'A'));
        expect(todos.find('todo-1', userId: 'alice')!.title, 'Batched');
        expect(notes.find('note-1', userId: 'alice')!.title, 'Batched too');

        final second = await post(batch_route.onRequest, '/batch', {
          'ops': [
            {
              'opId': 'op-4',
              'kind': 'todos',
              'id': 'todo-1',
              'type': 'upsert',
              'payload': {'id': 'todo-1', 'title': 'Stale'},
              'baseUpdatedAt': '2020-01-01T00:00:00.000Z',
            },
            {
              'opId': 'op-5',
              'kind': 'notes',
              'id': 'note-1',
              'type': 'delete',
              'baseUpdatedAt': answers[1]['data']['updated_at'],
            },
          ],
        });
        final later = await results(second);
        expect([for (final a in later) a['statusCode']], [409, 200]);
        expect(
          ((later[0]['error'] as Map)['current'] as Map)['title'],
          'Batched',
        );
        expect(notes.find('note-1', userId: 'alice')!.deletedAt, isNotNull);
      },
    );

    test('an operation whose baseUpdatedAt is not a time is a 400, alone — '
        'never applied without its conflict check', () async {
      await send(
        readings_id.onRequest,
        'PUT',
        '/readings/r1',
        'r1',
        body: {'sensor': 'thermometer', 'value': 20},
      );

      final response = await post(batch_route.onRequest, '/batch', {
        'ops': [
          upsert('op-1', 'r1', value: 30, base: 'not-a-date'),
          {
            'opId': 'op-2',
            'kind': 'readings',
            'id': 'r1',
            'type': 'delete',
            'baseUpdatedAt': 12345,
          },
          upsert('op-3', 'r2'),
        ],
      });

      expect(
        [for (final a in await results(response)) a['statusCode']],
        [400, 400, 200],
      );
      final stored = records['readings']!.get('r1')!;
      expect(stored.fields['value'], 20);
      expect(stored.deletedAt, isNull);
    });

    test('a kind the batch does not know is answered 404, the others go '
        'through', () async {
      final response = await post(batch_route.onRequest, '/batch', {
        'ops': [
          {
            'opId': 'op-1',
            'kind': 'widgets',
            'id': 'w1',
            'type': 'upsert',
            'payload': <String, Object?>{},
          },
          upsert('op-2', 'r1'),
        ],
      });

      expect(
        [for (final a in await results(response)) a['statusCode']],
        [404, 200],
      );
    });

    test('a throttle armed for its kind answers the whole request 429 with '
        'Retry-After, and applies nothing; one armed for another kind is '
        'left alone', () async {
      final armed = await post(
        simulate_throttle.onRequest,
        '/simulate/throttle',
        {'requests': 1, 'retryAfter': 2, 'kind': 'readings'},
      );
      expect(armed.statusCode, HttpStatus.ok);
      expect(simulations.armedFor('alice')['throttle'], {
        'requests': 1,
        'retryAfter': 2,
        'kind': 'readings',
      });

      final labels = await post(batch_route.onRequest, '/batch', {
        'ops': [
          {
            'opId': 'op-0',
            'kind': 'labels',
            'id': 'l1',
            'type': 'upsert',
            'payload': {'name': 'Home'},
          },
        ],
      });
      expect(labels.statusCode, HttpStatus.ok);

      final throttled = await post(batch_route.onRequest, '/batch', {
        'ops': [upsert('op-1', 'r1')],
      });
      expect(throttled.statusCode, 429);
      expect(throttled.headers['Retry-After'], '2');
      expect(records['readings']!.get('r1'), isNull);

      final after = await post(batch_route.onRequest, '/batch', {
        'ops': [upsert('op-1', 'r1')],
      });
      expect(after.statusCode, HttpStatus.ok);
      expect(simulations.armedFor('alice'), isNot(contains('throttle')));
    });
  });

  group('through the middleware', () {
    late _MockRequestContext chain;
    late UserDirectory users;
    late SimulationService served;
    late String token;
    late bool handled;

    setUpAll(() {
      registerFallbackValue(UserDirectory.new);
      registerFallbackValue(() => const AuthenticatedUser('fallback'));
      registerFallbackValue(TodoRepository.new);
      registerFallbackValue(NoteRepository.new);
      registerFallbackValue(AttachmentStore.new);
      registerFallbackValue(CaseRecords.new);
      registerFallbackValue(ChangeHub.new);
      registerFallbackValue(SocketIoFeed.new);
      registerFallbackValue(
        () => SimulationService(
          TodoRepository(),
          NoteRepository(),
          AttachmentStore(),
        ),
      );
    });

    AuthenticatedUser? caller;
    AuthenticatedUser? known;

    Future<Response> request(String path, {String method = 'GET'}) {
      caller = null;
      known = null;
      handled = false;
      when(() => chain.request).thenReturn(
        Request(
          method,
          Uri.parse('http://localhost:8080$path'),
          headers: {'Authorization': 'Bearer $token'},
        ),
      );
      return Future.value(
        root_middleware.middleware((_) {
          handled = true;
          return Response(body: 'handled');
        })(chain),
      );
    }

    setUp(() async {
      chain = _MockRequestContext();
      when(() => chain.provide<UserDirectory>(any())).thenAnswer((call) {
        users = (call.positionalArguments.first as UserDirectory Function())();
        return chain;
      });
      when(() => chain.provide<AuthenticatedUser>(any())).thenAnswer((call) {
        caller =
            (call.positionalArguments.first as AuthenticatedUser Function())();
        return chain;
      });
      when(() => chain.provide<AuthenticatedUser?>(any())).thenAnswer((call) {
        known =
            (call.positionalArguments.first as AuthenticatedUser? Function())();
        return chain;
      });
      when(() => chain.read<AuthenticatedUser>()).thenAnswer((_) => caller!);
      when(() => chain.read<AuthenticatedUser?>()).thenAnswer((_) => known);
      for (final provide in [
        () => chain.provide<TodoRepository>(any()),
        () => chain.provide<NoteRepository>(any()),
        () => chain.provide<AttachmentStore>(any()),
        () => chain.provide<CaseRecords>(any()),
        () => chain.provide<ChangeHub>(any()),
        () => chain.provide<SocketIoFeed>(any()),
      ]) {
        when(provide).thenReturn(chain);
      }
      when(() => chain.provide<SimulationService>(any())).thenAnswer((call) {
        served =
            (call.positionalArguments.first as SimulationService Function())();
        return chain;
      });
      token = 'unset';
      await request('/health');
      token = users.login('alice').token;
    });

    tearDown(() => served.resetUser('alice'));

    test('the feature kinds and /batch need a token', () async {
      token = 'nobody';
      for (final path in [
        '/labels',
        '/checklists/list-1',
        '/checklist_items',
        '/readings/r1',
        '/batch',
      ]) {
        final response = await request(path);
        expect(response.statusCode, HttpStatus.unauthorized, reason: path);
      }
    });

    test(
      'a throttled write of the kind is answered 429 with Retry-After '
      'before it reaches the route; the browser may read the header',
      () async {
        served.throttleNextWrites(
          user: 'alice',
          retryAfter: 3,
          kind: 'readings',
        );

        final other = await request('/labels/l1', method: 'PUT');
        expect(other.statusCode, HttpStatus.ok);

        final throttled = await request('/readings/r1', method: 'PUT');
        expect(throttled.statusCode, 429);
        expect(throttled.headers['Retry-After'], '3');
        expect(
          throttled.headers['Access-Control-Expose-Headers'],
          contains('Retry-After'),
        );
        expect(handled, isFalse);

        final next = await request('/readings/r1', method: 'PUT');
        expect(next.statusCode, HttpStatus.ok);
        expect(handled, isTrue);
      },
    );
  });
}
