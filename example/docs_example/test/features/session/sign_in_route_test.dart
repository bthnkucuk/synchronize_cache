import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_coordinator.dart';

/// `SignInRoute` on its own: `?next=` is a query parameter — read and
/// written by the route, not its identity — and names where the sign-in
/// leads.
void main() {
  late AppCoordinator coordinator;
  setUp(() => coordinator = AppCoordinator());
  tearDown(() => coordinator.dispose());

  test('its URL reads back, next and all', () async {
    final route = SignInRoute(next: '/app/notes');
    expect(route.toUri().toString(), '/app/sign-in?next=%2Fapp%2Fnotes');
    final parsed = await coordinator.parseRouteFromUri(route.toUri());
    expect(
      parsed,
      isA<SignInRoute>().having((r) => r.next, 'next', '/app/notes'),
    );
    expect(parsed!.toUri(), route.toUri());
  });

  test('without a next, its URL has no query', () {
    expect(SignInRoute().toUri().toString(), '/app/sign-in');
    expect(SignInRoute(next: '').toUri().hasQuery, isFalse);
  });

  test('next is not its identity: one sign-in, however many URLs lead to '
      'it', () {
    expect(SignInRoute(next: '/app/notes'), SignInRoute(next: '/app/lab'));
  });

  test('updateQueries fires the notifier and syncs the URL in place', () {
    final test = TestCoordinator();
    addTearDown(test.dispose);
    final route = SignInRoute();
    test.active = route;
    var fired = 0;
    route.queryNotifier.addListener(() => fired++);
    route.updateQueries(test, queries: {SignInRoute.nextKey: '/app/lab'});
    expect(fired, 1);
    expect(route.next, '/app/lab');
    expect(route.toUri().queryParameters, {'next': '/app/lab'});
    expect(test.rebuilds, hasLength(1));
    expect(test.navigated, isEmpty);
  });

  test('leads to the route next names — or the first tab, for a next that '
      'is missing, unknown, or the sign-in itself', () async {
    expect(
      await SignInRoute(next: '/app/notes').destination(coordinator),
      NotesTab(),
    );
    expect(
      await SignInRoute(next: '/app/todos/42').destination(coordinator),
      TodoDetailRoute(id: '42'),
    );
    for (final next in [null, '', 'relative', '/nowhere', '/app/sign-in']) {
      expect(
        await SignInRoute(next: next).destination(coordinator),
        TodosTab(),
        reason: '$next',
      );
    }
  });

  test('lives on the demo\'s stack', () {
    expect(SignInRoute().layout, DemoLayout);
  });
}
