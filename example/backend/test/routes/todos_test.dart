import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/models/todo.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/simulation_service.dart';

import '../../routes/todos/index.dart' as todos_index;
import '../../routes/todos/[id].dart' as todos_id;

class _MockRequestContext extends Mock implements RequestContext {}

void main() {
  late TodoRepository repository;
  late SimulationService simulationService;
  late _MockRequestContext context;

  setUp(() {
    repository = TodoRepository();
    simulationService = SimulationService(
      repository,
      NoteRepository(),
      AttachmentStore(),
    );
    context = _MockRequestContext();
    when(() => context.read<TodoRepository>()).thenReturn(repository);
    when(() => context.read<SimulationService>()).thenReturn(simulationService);
    // What the authentication middleware provides: the signed-in caller.
    when(() => context.read<AuthenticatedUser>())
        .thenReturn(const AuthenticatedUser('alice'));
  });

  tearDown(() {
    repository.clear();
  });

  group('POST /todos', () {
    test('creates a todo with generated id', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/todos'),
          body: jsonEncode({'title': 'Test Todo'}),
        ),
      );

      final response = await todos_index.onRequest(context);

      expect(response.statusCode, HttpStatus.created);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['id'], isNotEmpty);
      expect(body['title'], 'Test Todo');
      expect(body['completed'], false);
      expect(body['priority'], 3);
    });

    test('creates a todo with client-provided id', () async {
      when(() => context.request).thenReturn(
        Request.post(
          Uri.parse('http://localhost/todos'),
          body: jsonEncode({'id': 'custom-id', 'title': 'Test Todo'}),
        ),
      );

      final response = await todos_index.onRequest(context);

      expect(response.statusCode, HttpStatus.created);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['id'], 'custom-id');
    });
  });

  group('GET /todos', () {
    test('returns empty list when no todos', () async {
      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/todos')));

      final response = await todos_index.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['items'], isEmpty);
    });

    test('returns list of todos', () async {
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'First',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      repository.create(
        Todo(
          id: 'todo-2',
          userId: 'alice',
          title: 'Second',
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/todos')));

      final response = await todos_index.onRequest(context);

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['items'], hasLength(2));
    });

    test('includes tombstones, unless includeDeleted=false', () async {
      final now = DateTime.now().toUtc();
      repository
        ..create(
          Todo(id: 'alive', userId: 'alice', title: 'Alive', updatedAt: now),
        )
        ..create(
          Todo(id: 'gone', userId: 'alice', title: 'Gone', updatedAt: now),
        )
        ..delete('gone', userId: 'alice');

      Future<List<Map<String, dynamic>>> items(String query) async {
        when(() => context.request)
            .thenReturn(Request.get(Uri.parse('http://localhost/todos$query')));
        final response = await todos_index.onRequest(context);
        final body = jsonDecode(await response.body()) as Map<String, dynamic>;
        return (body['items'] as List).cast<Map<String, dynamic>>();
      }

      // What RestTransport sends, and what a client that says nothing gets.
      for (final query in ['?includeDeleted=true', '']) {
        final all = await items(query);
        expect(all.map((t) => t['id']).toSet(), {'alive', 'gone'});
        final tombstone = all.singleWhere((t) => t['id'] == 'gone');
        expect(tombstone['deleted_at'], isNotNull);
      }

      final alive = await items('?includeDeleted=false');
      expect(alive.map((t) => t['id']), ['alive']);
    });

    test('a poisoned list carries one unreadable record in front of the real '
        'ones, once', () async {
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Real',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      simulationService.poisonNextLists(user: 'alice', kind: 'todos');
      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/todos')));

      Future<List<Map<String, dynamic>>> list() async {
        final response = await todos_index.onRequest(context);
        final body = jsonDecode(await response.body()) as Map<String, dynamic>;
        return (body['items'] as List).cast<Map<String, dynamic>>();
      }

      final poisoned = await list();
      expect(poisoned, hasLength(2));
      expect(poisoned.first['id'], startsWith('!poisoned-'));
      expect(poisoned.first['title'], isNull);
      expect(poisoned.first['updated_at'], poisoned.last['updated_at']);
      expect(poisoned.last['id'], 'todo-1');

      expect(await list(), hasLength(1));
    });

    test('armed list failures let some requests through first', () async {
      simulationService.failListsAfter(
        user: 'alice',
        after: 1,
        count: 1,
        status: 503,
      );
      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/todos')));

      final statuses = [
        for (var i = 0; i < 3; i++)
          (await todos_index.onRequest(context)).statusCode,
      ];

      expect(statuses, [200, 503, 200]);
    });

    test('an armed empty page has no items, names a next page, and the '
        'request for that page starts from the top', () async {
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'First',
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      simulationService.answerNextListsWithEmptyPage(user: 'alice');

      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/todos')));
      final empty = await todos_index.onRequest(context);
      final emptyBody = jsonDecode(await empty.body()) as Map<String, dynamic>;

      expect(emptyBody['items'], isEmpty);
      final token = emptyBody['nextPageToken'] as String;
      expect(empty.headers['X-Next-Page-Token'], token);

      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/todos?pageToken=$token')),
      );
      final next = await todos_index.onRequest(context);
      final nextBody = jsonDecode(await next.body()) as Map<String, dynamic>;

      expect(nextBody['items'], hasLength(1));
      expect(nextBody.containsKey('nextPageToken'), isFalse);
    });

    test('rows written in the same millisecond as the last one of a page '
        'are served by the next page: updatedSince with afterId is a keyset, '
        'updatedSince alone is inclusive (>=)', () async {
      final at = DateTime.utc(2026, 9, 28, 12, 0, 0, 500);
      for (final id in ['a', 'b', 'c']) {
        repository.create(
          Todo(id: 'todo-$id', userId: 'alice', title: id, updatedAt: at),
        );
      }
      final since = Uri.encodeQueryComponent(at.toIso8601String());

      when(() => context.request).thenReturn(
        Request.get(
          Uri.parse(
            'http://localhost/todos?updatedSince=$since&afterId=todo-b',
          ),
        ),
      );
      final next = await todos_index.onRequest(context);
      final nextBody = jsonDecode(await next.body()) as Map<String, dynamic>;
      expect(
        [for (final item in nextBody['items'] as List) item['id']],
        ['todo-c'],
      );

      // docs/backend-transport.md: "Return records where updated_at >=
      // value" — the records of that very time are served. It used to be
      // ">"; the conformance kit's paging.position found it.
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/todos?updatedSince=$since')),
      );
      final inclusive = await todos_index.onRequest(context);
      final inclusiveBody =
          jsonDecode(await inclusive.body()) as Map<String, dynamic>;
      expect(
        [for (final item in inclusiveBody['items'] as List) item['id']],
        ['todo-a', 'todo-b', 'todo-c'],
      );
    });
  });

  // Found by the edge-case round (F-7) and the conformance kit's
  // upsert.unreadable-base: a base that is there but not a time is a client
  // error, never a write without its conflict check.
  group('a _baseUpdatedAt the server cannot read', () {
    setUp(() {
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Original',
          updatedAt: DateTime.utc(2026, 9, 1),
        ),
      );
    });

    for (final base in <Object>['not-a-date', 12345, '']) {
      test(
        'PUT with ${jsonEncode(base)} is a 400, and changes nothing',
        () async {
          when(() => context.request).thenReturn(
            Request.put(
              Uri.parse('http://localhost/todos/todo-1'),
              body: jsonEncode({'title': 'Written', '_baseUpdatedAt': base}),
            ),
          );
          final response = await todos_id.onRequest(context, 'todo-1');

          expect(response.statusCode, HttpStatus.badRequest);
          expect(
            (jsonDecode(await response.body()) as Map)['error'],
            contains('_baseUpdatedAt'),
          );
          expect(repository.find('todo-1', userId: 'alice')!.title, 'Original');
        },
      );
    }

    for (final (how, request) in [
      (
        '?_baseUpdatedAt=not-a-date',
        Request.delete(
          Uri.parse('http://localhost/todos/todo-1?_baseUpdatedAt=not-a-date'),
        ),
      ),
      (
        'X-Base-Updated-At: not-a-date',
        Request.delete(
          Uri.parse('http://localhost/todos/todo-1'),
          headers: {'X-Base-Updated-At': 'not-a-date'},
        ),
      ),
    ]) {
      test('DELETE with $how is a 400, and deletes nothing', () async {
        when(() => context.request).thenReturn(request);
        final response = await todos_id.onRequest(context, 'todo-1');

        expect(response.statusCode, HttpStatus.badRequest);
        expect(repository.find('todo-1', userId: 'alice')!.deletedAt, isNull);
      });
    }
  });

  group('GET /todos — what a pull has served', () {
    test('a record written after a pull is stamped after every version the '
        'pull may have served, even in the same millisecond: it never lands '
        'behind the cursor of the client that pulled', () async {
      Future<DateTime> put(String id) async {
        when(() => context.request).thenReturn(
          Request.put(
            Uri.parse('http://localhost/todos/$id'),
            body: jsonEncode({'title': id}),
          ),
        );
        final response = await todos_id.onRequest(context, id);
        final body = jsonDecode(await response.body()) as Map<String, dynamic>;
        return DateTime.parse(body['updated_at'] as String);
      }

      for (var round = 0; round < 20; round++) {
        final served = await put('todo-z$round');
        when(() => context.request).thenReturn(
          Request.get(
            Uri.parse(
              'http://localhost/todos?limit=1000&updatedSince='
              '${Uri.encodeQueryComponent(served.toIso8601String())}',
            ),
          ),
        );
        await todos_index.onRequest(context);
        // A smaller id: at the same version it would sort before the row
        // the client's cursor stands on.
        final next = await put('todo-a$round');
        expect(next.isAfter(served), isTrue, reason: 'round $round');
      }
    });
  });

  group('GET /todos/:id', () {
    test('returns todo by id', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
      );

      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/todos/todo-1')));

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['id'], 'todo-1');
      expect(body['title'], 'Test');
    });

    test('returns 404 for non-existent todo', () async {
      when(() => context.request).thenReturn(
        Request.get(Uri.parse('http://localhost/todos/non-existent')),
      );

      final response = await todos_id.onRequest(context, 'non-existent');

      expect(response.statusCode, HttpStatus.notFound);
    });
  });

  group('PUT /todos/:id', () {
    test('updates todo without conflict check', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Original', updatedAt: now),
      );

      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': 'Updated'}),
          headers: {},
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['title'], 'Updated');
    });

    // The app stores 255 characters of a title. A longer one written here
    // would be skipped by every device's pull, for good — so it never is.
    test('refuses a title longer than the clients can store, naming the '
        'field and the limit', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Original', updatedAt: now),
      );

      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': 'x' * 256}),
          headers: {},
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.badRequest);
      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(
        body['error'],
        'title must be at most 255 characters, and this one has 256',
      );
      expect(repository.get('todo-1')!.title, 'Original');
    });

    test('takes a title of exactly the longest length', () async {
      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': 'x' * 255}),
          headers: {},
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.ok);
      expect(repository.get('todo-1')!.title, hasLength(255));
    });

    test('returns 409 conflict when base_updated_at mismatch', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Original', updatedAt: now),
      );

      final oldTimestamp = now.subtract(const Duration(hours: 1));

      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({
            'title': 'Updated',
            '_baseUpdatedAt': oldTimestamp.toIso8601String(),
          }),
          headers: {},
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.conflict);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'conflict');
      expect(body['current'], isNotNull);
      expect(body['current']['title'], 'Original');
    });

    test('a poisoned conflict reports a record nobody can read — for the '
        'record it was armed for, as often as it was armed', () async {
      final now = DateTime.now().toUtc();
      repository
        ..create(
          Todo(
            id: 'todo-1',
            userId: 'alice',
            title: 'Original',
            updatedAt: now,
          ),
        )
        ..create(
          Todo(id: 'todo-2', userId: 'alice', title: 'Other', updatedAt: now),
        );
      simulationService.poisonNextConflicts(user: 'alice', entityId: 'todo-1');

      Future<Map<String, dynamic>> conflictOf(String id) async {
        when(() => context.request).thenReturn(
          Request.put(
            Uri.parse('http://localhost/todos/$id'),
            body: jsonEncode({
              'title': 'Updated',
              '_baseUpdatedAt': now
                  .subtract(const Duration(hours: 1))
                  .toIso8601String(),
            }),
            headers: {},
          ),
        );
        final response = await todos_id.onRequest(context, id);
        expect(response.statusCode, HttpStatus.conflict);
        final body = jsonDecode(await response.body()) as Map<String, dynamic>;
        return body['current'] as Map<String, dynamic>;
      }

      // Another record's conflict is untouched and does not use it up.
      expect((await conflictOf('todo-2'))['title'], 'Other');

      final poisoned = await conflictOf('todo-1');
      expect(poisoned['id'], 'todo-1');
      expect(poisoned['title'], isNull);
      expect(poisoned['completed'], isNull);
      expect(poisoned['updated_at'], isNotNull);

      expect((await conflictOf('todo-1'))['title'], 'Original');
    });

    test('updates with X-Force-Update header ignoring conflict', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Original', updatedAt: now),
      );

      final oldTimestamp = now.subtract(const Duration(hours: 1));

      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({
            'title': 'Force Updated',
            '_baseUpdatedAt': oldTimestamp.toIso8601String(),
          }),
          headers: {'x-force-update': 'true'},
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['title'], 'Force Updated');
    });

    test('respects idempotency key', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Original', updatedAt: now),
      );

      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': 'First Update'}),
          headers: {'x-idempotency-key': 'idem-key-1'},
        ),
      );

      final response1 = await todos_id.onRequest(context, 'todo-1');
      expect(response1.statusCode, HttpStatus.ok);

      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': 'Second Update'}),
          headers: {'x-idempotency-key': 'idem-key-1'},
        ),
      );

      final response2 = await todos_id.onRequest(context, 'todo-1');
      expect(response2.statusCode, HttpStatus.ok);

      final body = jsonDecode(await response2.body()) as Map<String, dynamic>;
      expect(body['title'], 'First Update');
    });
  });

  // Found by the conformance kit (packages/offline_first_sync_conformance):
  // idempotency.replay-later and timestamps.versions.
  group('PUT /todos/:id — answers and versions', () {
    Future<Map<String, dynamic>> put(
      String title, {
      String? key,
      String? base,
    }) async {
      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': title, '_baseUpdatedAt': ?base}),
          headers: {'x-idempotency-key': ?key},
        ),
      );
      final response = await todos_id.onRequest(context, 'todo-1');
      expect(response.statusCode, HttpStatus.ok, reason: title);
      return jsonDecode(await response.body()) as Map<String, dynamic>;
    }

    test('sent again under its key after a later write of the record, a PUT '
        'answers what it answered then — and the later write stays', () async {
      final mine = await put('Mine', key: 'op-1');
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final later = await put(
        "Another device's",
        key: 'op-2',
        base: mine['updated_at'] as String,
      );

      final again = await put('Mine', key: 'op-1');

      expect(again['updated_at'], mine['updated_at']);
      expect(again['title'], 'Mine');
      final stored = repository.find('todo-1', userId: 'alice')!;
      expect(stored.title, "Another device's");
      expect(stored.updatedAt.toIso8601String(), later['updated_at']);
    });

    test(
      'every write of a record gets a version later than the one it '
      'replaces — twenty in a row, most of them in one millisecond',
      () async {
        String? base;
        final versions = <DateTime>[];
        for (var edit = 0; edit < 20; edit++) {
          final answer = await put('Edit $edit', base: base);
          base = answer['updated_at'] as String;
          versions.add(DateTime.parse(base));
        }
        for (var edit = 1; edit < versions.length; edit++) {
          expect(
            versions[edit].isAfter(versions[edit - 1]),
            isTrue,
            reason: 'edit $edit: ${versions[edit]} after ${versions[edit - 1]}',
          );
        }
      },
    );
  });

  // F-5 of the edge-case round (2026-10-02): a creation carries no
  // version, so the same id created on two devices was a silent overwrite.
  // RestTransport sends a creation with `If-None-Match: *`.
  group('PUT /todos/:id with If-None-Match: * (a creation)', () {
    Future<Response> create(
      String title, {
      Map<String, String> headers = const {},
    }) {
      when(() => context.request).thenReturn(
        Request.put(
          Uri.parse('http://localhost/todos/todo-1'),
          body: jsonEncode({'title': title}),
          headers: {'if-none-match': '*', ...headers},
        ),
      );
      return todos_id.onRequest(context, 'todo-1');
    }

    test('stores a record nobody has created yet', () async {
      final response = await create('Mine');

      expect(response.statusCode, HttpStatus.ok);
      expect(repository.get('todo-1')!.title, 'Mine');
    });

    test('answers 409 with the record another device created under the '
        'id, and writes nothing', () async {
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Theirs',
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      final response = await create('Mine');

      expect(response.statusCode, HttpStatus.conflict);
      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'conflict');
      expect(body['current']['title'], 'Theirs');
      expect(repository.get('todo-1')!.title, 'Theirs');
    });

    test('creates the record again over a tombstone', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Deleted',
          updatedAt: now,
          deletedAt: now,
        ),
      );

      final response = await create('Mine');

      expect(response.statusCode, HttpStatus.ok);
      expect(repository.get('todo-1')!.title, 'Mine');
      expect(repository.get('todo-1')!.deletedAt, isNull);
    });

    test(
      'a creation sent again under its key after it was applied is '
      'answered with the record, not with a conflict against itself',
      () async {
        final first = await create(
          'Mine',
          headers: {'x-idempotency-key': 'k1'},
        );
        final again = await create(
          'Mine',
          headers: {'x-idempotency-key': 'k1'},
        );

        expect(first.statusCode, HttpStatus.ok);
        expect(again.statusCode, HttpStatus.ok);
        final body = jsonDecode(await again.body()) as Map<String, dynamic>;
        expect(body['title'], 'Mine');
      },
    );

    test('X-Force-Update writes over the record all the same', () async {
      repository.create(
        Todo(
          id: 'todo-1',
          userId: 'alice',
          title: 'Theirs',
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      final response = await create(
        'Mine',
        headers: {'x-force-update': 'true'},
      );

      expect(response.statusCode, HttpStatus.ok);
      expect(repository.get('todo-1')!.title, 'Mine');
    });

    test(
      'another user\'s record under the id is not found, as always',
      () async {
        repository.create(
          Todo(
            id: 'todo-1',
            userId: 'bob',
            title: 'Bob\'s',
            updatedAt: DateTime.now().toUtc(),
          ),
        );

        final response = await create('Mine');

        expect(response.statusCode, HttpStatus.notFound);
      },
    );
  });

  group('DELETE /todos/:id', () {
    test('soft deletes todo', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
      );

      when(() => context.request).thenReturn(
        Request.delete(Uri.parse('http://localhost/todos/todo-1'), headers: {}),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.noContent);

      final todo = repository.get('todo-1');
      expect(todo!.deletedAt, isNotNull);
    });

    test('returns 404 for non-existent todo', () async {
      when(() => context.request).thenReturn(
        Request.delete(
          Uri.parse('http://localhost/todos/non-existent'),
          headers: {},
        ),
      );

      final response = await todos_id.onRequest(context, 'non-existent');

      expect(response.statusCode, HttpStatus.notFound);
    });

    // What RestTransport actually sends: a DELETE has no body, so the version
    // travels in the query string.
    group('with ?_baseUpdatedAt', () {
      test('deletes when the version still matches', () async {
        final now = DateTime.utc(2026, 9, 19, 18, 17, 8, 281);
        repository.create(
          Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
        );

        when(() => context.request).thenReturn(
          Request.delete(
            Uri.parse(
              'http://localhost/todos/todo-1'
              '?_baseUpdatedAt=${Uri.encodeQueryComponent(now.toIso8601String())}',
            ),
            headers: {},
          ),
        );

        final response = await todos_id.onRequest(context, 'todo-1');

        expect(response.statusCode, HttpStatus.noContent);
        expect(repository.get('todo-1')!.deletedAt, isNotNull);
      });

      test('returns 409 with the current record on a stale version', () async {
        final now = DateTime.utc(2026, 9, 19, 18, 17, 8, 281);
        repository.create(
          Todo(
            id: 'todo-1',
            userId: 'alice',
            title: 'Edited elsewhere',
            updatedAt: now,
          ),
        );
        final stale = now.subtract(const Duration(hours: 1));

        when(() => context.request).thenReturn(
          Request.delete(
            Uri.parse(
              'http://localhost/todos/todo-1'
              '?_baseUpdatedAt=${Uri.encodeQueryComponent(stale.toIso8601String())}',
            ),
            headers: {},
          ),
        );

        final response = await todos_id.onRequest(context, 'todo-1');

        expect(response.statusCode, HttpStatus.conflict);

        final body = jsonDecode(await response.body()) as Map<String, dynamic>;
        expect(body['error'], 'conflict');
        expect(body['current']['title'], 'Edited elsewhere');
        // The record must survive a rejected delete.
        expect(repository.get('todo-1')!.deletedAt, isNull);
      });

      test('X-Force-Delete wins over a stale version', () async {
        final now = DateTime.utc(2026, 9, 19, 18, 17, 8, 281);
        repository.create(
          Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
        );
        final stale = now.subtract(const Duration(hours: 1));

        when(() => context.request).thenReturn(
          Request.delete(
            Uri.parse(
              'http://localhost/todos/todo-1'
              '?_baseUpdatedAt=${Uri.encodeQueryComponent(stale.toIso8601String())}',
            ),
            headers: {'x-force-delete': 'true'},
          ),
        );

        expect(
          (await todos_id.onRequest(context, 'todo-1')).statusCode,
          HttpStatus.noContent,
        );
      });
    });

    test('returns 409 conflict with X-Base-Updated-At mismatch', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
      );

      final oldTimestamp = now.subtract(const Duration(hours: 1));

      when(() => context.request).thenReturn(
        Request.delete(
          Uri.parse('http://localhost/todos/todo-1'),
          headers: {'x-base-updated-at': oldTimestamp.toIso8601String()},
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.conflict);

      final body = jsonDecode(await response.body()) as Map<String, dynamic>;
      expect(body['error'], 'conflict');
      expect(body['current'], isNotNull);
    });

    test('deletes with X-Force-Delete header ignoring conflict', () async {
      final now = DateTime.now().toUtc();
      repository.create(
        Todo(id: 'todo-1', userId: 'alice', title: 'Test', updatedAt: now),
      );

      final oldTimestamp = now.subtract(const Duration(hours: 1));

      when(() => context.request).thenReturn(
        Request.delete(
          Uri.parse('http://localhost/todos/todo-1'),
          headers: {
            'x-base-updated-at': oldTimestamp.toIso8601String(),
            'x-force-delete': 'true',
          },
        ),
      );

      final response = await todos_id.onRequest(context, 'todo-1');

      expect(response.statusCode, HttpStatus.noContent);
    });
  });
}
