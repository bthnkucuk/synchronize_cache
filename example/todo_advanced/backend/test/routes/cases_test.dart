import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:todo_advanced_backend/auth/authentication.dart';
import 'package:todo_advanced_backend/repositories/attachment_store.dart';
import 'package:todo_advanced_backend/repositories/case_record_repository.dart';
import 'package:todo_advanced_backend/repositories/note_repository.dart';
import 'package:todo_advanced_backend/repositories/todo_repository.dart';
import 'package:todo_advanced_backend/services/simulation_service.dart';

import '../../routes/counters/[id].dart' as counters_id;
import '../../routes/progress/[id].dart' as progress_id;
import '../../routes/simulate/edit.dart' as simulate_edit;
import '../../routes/simulate/seed.dart' as simulate_seed;
import '../../routes/tags/[id].dart' as tags_id;
import '../../routes/tags/index.dart' as tags_index;
import '../../routes/todos/[id].dart' as todos_id;

class _MockRequestContext extends Mock implements RequestContext {}

/// The kinds of the conflict-strategy cases — `tags`, `preferences`,
/// `progress`, `counters` — served like `/todos`: the version check, the
/// tombstone, paging, the few checks their clients need; the device stamp
/// on every record (`device_id`, from `X-Device-Id`); and the two hooks of
/// the Lab's other device, `/simulate/edit` and `/simulate/seed`.
void main() {
  late TodoRepository todos;
  late CaseRecords cases;
  late SimulationService simulations;
  late _MockRequestContext context;

  setUp(() {
    todos = TodoRepository();
    cases = CaseRecords();
    simulations = SimulationService(
      todos,
      NoteRepository(),
      AttachmentStore(),
      cases,
    );
    context = _MockRequestContext();
    when(() => context.read<TodoRepository>()).thenReturn(todos);
    when(() => context.read<CaseRecords>()).thenReturn(cases);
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

  Future<Response> hook(
    Future<Response> Function(RequestContext context) route,
    Map<String, Object?> body, {
    Map<String, String> headers = const {},
  }) {
    when(() => context.request).thenReturn(
      Request.post(
        Uri.parse('http://localhost/simulate'),
        body: jsonEncode(body),
        headers: headers,
      ),
    );
    return route(context);
  }

  group('the device stamp', () {
    test('a write is stored with the device of its X-Device-Id, over what '
        'the body says', () async {
      final response = await send(
        tags_id.onRequest,
        'PUT',
        '/tags/t1',
        't1',
        body: {'name': 'work', 'device_id': 'Z'},
        headers: {'X-Device-Id': 'A'},
      );

      expect(response.statusCode, HttpStatus.ok);
      expect((await json(response))['device_id'], 'A');
    });

    test("without the header the body's device_id is kept", () async {
      final response = await send(
        todos_id.onRequest,
        'PUT',
        '/todos/t1',
        't1',
        body: {'title': 'Buy milk', 'device_id': 'B'},
      );

      expect((await json(response))['device_id'], 'B');
      expect(todos.get('t1')!.deviceId, 'B');
    });

    test('a tombstone says the device that deleted it', () async {
      await send(
        todos_id.onRequest,
        'PUT',
        '/todos/t1',
        't1',
        body: {'title': 'Buy milk'},
        headers: {'X-Device-Id': 'A'},
      );

      final response = await send(
        todos_id.onRequest,
        'DELETE',
        '/todos/t1',
        't1',
        headers: {'X-Device-Id': 'B', 'X-Force-Delete': 'true'},
      );

      expect(response.statusCode, HttpStatus.noContent);
      expect(todos.get('t1')!.deletedAt, isNotNull);
      expect(todos.get('t1')!.deviceId, 'B');
    });
  });

  group('the case kinds', () {
    test('keep the record as sent, and the server its own fields', () async {
      final response = await send(
        tags_id.onRequest,
        'PUT',
        '/tags/t1',
        't1',
        body: {
          'name': 'work',
          'color': 'sky',
          'user_id': 'mallory',
          'updated_at': '2000-01-01T00:00:00.000Z',
          'deleted_at_local': '2000-01-01T00:00:00.000Z',
        },
      );

      final stored = await json(response);
      expect(stored['name'], 'work');
      expect(stored['color'], 'sky');
      expect(stored['user_id'], 'alice');
      expect(stored['updated_at'], isNot('2000-01-01T00:00:00.000Z'));
      expect(stored, isNot(contains('deleted_at_local')));
    });

    test('answer an edit of a version that is not the current one with a '
        'conflict and the current record', () async {
      final first = await json(
        await send(
          tags_id.onRequest,
          'PUT',
          '/tags/t1',
          't1',
          body: {'name': 'work'},
        ),
      ); // Versions are milliseconds: a write in the same one would carry the
      // same version, and be no newer.
      await Future<void>.delayed(const Duration(milliseconds: 2));

      await send(
        tags_id.onRequest,
        'PUT',
        '/tags/t1',
        't1',
        body: {'name': 'team', '_baseUpdatedAt': first['updated_at']},
      );

      final response = await send(
        tags_id.onRequest,
        'PUT',
        '/tags/t1',
        't1',
        body: {'name': 'office', '_baseUpdatedAt': first['updated_at']},
      );

      expect(response.statusCode, HttpStatus.conflict);
      expect(((await json(response))['current'] as Map)['name'], 'team');
    });

    test('refuse what their clients could not store', () async {
      Future<int> status(
        Future<Response> Function(RequestContext, String) route,
        String kind,
        Map<String, Object?> body,
      ) async =>
          (await send(route, 'PUT', '/$kind/x', 'x', body: body)).statusCode;

      expect(
        await status(tags_id.onRequest, 'tags', {}),
        HttpStatus.badRequest,
      );
      expect(
        await status(progress_id.onRequest, 'progress', {
          'title': 'Dune',
          'page': -1,
        }),
        HttpStatus.badRequest,
      );
      expect(
        await status(counters_id.onRequest, 'counters', {
          'name': 'Water',
          'counts': {'A': 'many'},
        }),
        HttpStatus.badRequest,
      );
      expect(
        await status(counters_id.onRequest, 'counters', {
          'name': 'Water',
          'counts': {'A': 2},
        }),
        HttpStatus.ok,
      );
    });
  });

  group('the other device', () {
    setUp(() async {
      await send(
        tags_id.onRequest,
        'PUT',
        '/tags/t1',
        't1',
        body: {'name': 'work', 'color': 'sky'},
      );
    });

    test('/simulate/edit changes only the fields it names, stamped with its '
        'device, and makes a new version', () async {
      final before = cases['tags']!.get('t1')!;

      final response = await hook(
        simulate_edit.onRequest,
        {
          'kind': 'tags',
          'id': 't1',
          'fields': {'name': 'team'},
        },
        headers: {'X-Device-Id': 'LAB'},
      );

      expect(response.statusCode, HttpStatus.ok);
      final after = cases['tags']!.get('t1')!;
      expect(after.fields, {'name': 'team', 'color': 'sky'});
      expect(after.deviceId, 'LAB');
      expect(
        after.updatedAt.isAfter(before.updatedAt) ||
            after.updatedAt.isAtSameMomentAs(before.updatedAt),
        isTrue,
      );
    });

    test('/simulate/edit without a device is the server\'s own change, and '
        'another user\'s record is not found', () async {
      await hook(simulate_edit.onRequest, {
        'kind': 'tags',
        'id': 't1',
        'fields': {'color': 'pink'},
      });
      expect(cases['tags']!.get('t1')!.deviceId, 'SERVER');

      when(() => context.read<AuthenticatedUser?>())
          .thenReturn(const AuthenticatedUser('bob'));
      final response = await hook(simulate_edit.onRequest, {
        'kind': 'tags',
        'id': 't1',
        'fields': {'name': 'mine now'},
      });
      expect(response.statusCode, HttpStatus.notFound);
    });

    test('/simulate/seed writes many records at once, which a pull reads '
        'page by page', () async {
      final response = await hook(
        simulate_seed.onRequest,
        {'kind': 'tags', 'count': 5, 'prefix': 'bulk'},
        headers: {'X-Device-Id': 'LAB'},
      );

      expect(response.statusCode, HttpStatus.ok);
      expect((await json(response))['count'], 5);
      expect(cases['tags']!.get('bulk-3')!.fields['name'], 'bulk 3');
      expect(cases['tags']!.get('bulk-3')!.deviceId, 'LAB');

      when(() => context.request)
          .thenReturn(Request.get(Uri.parse('http://localhost/tags?limit=4')));
      final page = await json(await tags_index.onRequest(context));
      expect(page['items'], hasLength(4));
      expect(page['nextPageToken'], isNotNull);
    });

    test('/simulate/seed refuses a count it will not write', () async {
      final response = await hook(simulate_seed.onRequest, {
        'kind': 'tags',
        'count': SimulationService.maxSeed + 1,
      });
      expect(response.statusCode, HttpStatus.badRequest);
    });
  });
}
