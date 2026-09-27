import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/rules/already_signed_in_rule.dart';
import 'package:docs_example/config/router/rules/force_to_todos_rule.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/sticky_query.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/views/sign_in_view.dart';
import 'package:docs_example/features/todos/views/todo_detail_view.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zenrouter/zenrouter.dart';

/// The redirect chain — ire's `AppRoute.redirectRules`: the coordinator
/// lists the app-wide rules once, every route runs them, and a route adds
/// its own after them.
void main() {
  late AppCoordinator coordinator;
  setUp(() => coordinator = AppCoordinator());
  tearDown(() => coordinator.dispose());

  test('every route runs the app-wide chain, in the order the coordinator '
      'lists it', () {
    for (final route in [DocsPageRoute(slug: 'x'), TodosTab(), SignInRoute()]) {
      expect(route.redirectRules, [
        isA<SignInRequiredRule>(),
        isA<AlreadySignedInRule>(),
      ]);
    }
  });

  test('a route adds its own rule after the chain: /app goes on to the '
      'first tab', () async {
    final index = DemoIndexRoute();
    expect(index.redirectRules.last, isA<ForceToTodosRule>());
    expect(await index.redirectWith(coordinator), TodosTab());
  });

  test('a route the chain has no opinion about is shown as it is', () async {
    final page = DocsPageRoute(slug: 'x');
    expect(await page.redirectWith(coordinator), same(page));
  });

  test('the way back from the sign-in leaves the sticky query out — the '
      'sign-in\'s own URL carries it', () {
    StickyQuery.configure({'device': 'B'});
    addTearDown(() => StickyQuery.configure(const {}));
    expect(SignInRequiredRule.nextOf(TodoDetailRoute(id: '4')), '/app/todos/4');
  });

  group('with a session', () {
    late DeviceDatabase deviceDb;
    late SessionCubit session;

    setUp(() async {
      deviceDb = DeviceDatabase(NativeDatabase.memory());
      session = SessionCubit(
        device: const Device('A'),
        settings: DeviceSettings(deviceDb),
        openSession: (_) => throw UnimplementedError('no backend here'),
        deleteDatabase: (_) async {},
        releaseScreens: () async {},
      );
      DI.registerSingleton<SessionCubit>(session);
      await session.restore();
    });

    tearDown(() async {
      await DI.unregister<SessionCubit>();
      await session.close();
      await deviceDb.close();
    });

    test('nobody signed in: a screen of the demo sends the visitor to the '
        'sign-in, with the way back', () async {
      final target = await RouteRedirect.resolve<AppRoute>(
        NotesTab(),
        coordinator,
      );
      expect(
        target,
        isA<SignInRoute>().having((r) => r.next, 'next', '/app/notes'),
      );
    });

    test('nobody signed in: the sign-in stays', () async {
      final signIn = SignInRoute(next: '/app/lab');
      expect(
        await RouteRedirect.resolve<AppRoute>(signIn, coordinator),
        same(signIn),
      );
    });

    test(
      'nobody signed in: /app ends at the sign-in, for the first tab',
      () async {
        final target = await RouteRedirect.resolve<AppRoute>(
          DemoIndexRoute(),
          coordinator,
        );
        expect(
          target,
          isA<SignInRoute>().having((r) => r.next, 'next', '/app/todos'),
        );
      },
    );
  });
}
