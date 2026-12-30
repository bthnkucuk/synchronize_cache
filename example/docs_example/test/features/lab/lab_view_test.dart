import 'dart:convert';

import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/views/lab_view.dart';
import 'package:docs_example/features/lab/views/search_lab_view.dart';
import 'package:docs_example/features/lab/widgets/experiment_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/demo_window.dart';
import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The lab tab: eighteen experiments driven by hand, and the three pages that
/// check by themselves. The ARMED stamps show what the server has armed for
/// the user — `GET /simulate/state` — not what the page remembers asking
/// for. Ported from the earlier demo's `lab_screen_widget_test.dart`.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<TestApp> open(
    WidgetTester tester, {
    Map<String, Map<String, Object?>> armed = const {},
    TestScreen screen = TestScreen.desktop,
  }) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    app.backend.armed['alice'] = {
      for (final MapEntry(:key, :value) in armed.entries) key: {...value},
    };
    await app.pump(tester, location: '/app/lab', screen: screen);
    return app;
  }

  Finder card(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(ExperimentCard),
  );

  Finder inCard(String title, Finder finder) =>
      find.descendant(of: card(title), matching: finder);

  /// Scrolls the card [title] into view: the list builds its cards as they
  /// scroll in.
  Future<void> show(WidgetTester tester, TestApp app, String title) async {
    await tester.scrollUntilVisible(
      find.text(title),
      300,
      scrollable: find
          .descendant(
            of: find.byType(LabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(card(title));
    await app.settle(tester);
  }

  Future<void> tap(WidgetTester tester, TestApp app, Finder finder) async {
    await tester.tap(finder);
    await TestApp.realTurn(tester);
    await app.settle(tester);
  }

  bool armedStamp(WidgetTester tester, String title) =>
      tester.widget<ExperimentCard>(card(title)).armed;

  Finder toast(String text) =>
      find.descendant(of: DemoWindowFinder.window, matching: find.text(text));

  testWidgets('it offers the cases, the eighteen experiments and the three '
      'pages that check by themselves, each in a tab of its own', (
    tester,
  ) async {
    final app = await open(tester);

    expect(find.text('Make the sync misbehave'), findsOneWidget);
    expect(
      find.text('Cases — every feature, one runnable example'),
      findsOneWidget,
    );
    // The pages come after the cases, the two-devices and the tables cards:
    // the list builds them as they scroll in.
    for (final title in ['Sync scenarios', 'Search lab', 'Users lab']) {
      await tester.scrollUntilVisible(
        find.text(title, skipOffstage: false),
        300,
        scrollable: find
            .descendant(
              of: find.byType(LabView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await app.settle(tester);
      expect(find.text(title), findsOneWidget, reason: title);
    }
    // The experiments come after the cases card and the pages: the list
    // builds their header as it scrolls in.
    await tester.scrollUntilVisible(
      find.text('Experiments', skipOffstage: false),
      300,
      scrollable: find
          .descendant(
            of: find.byType(LabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await app.settle(tester);
    expect(
      tester
          .widgetList<AppSectionHeader>(find.byType(AppSectionHeader))
          .where((header) => header.title == 'Experiments')
          .single
          .count,
      18,
    );
    await show(tester, app, 'Two tabs of this device');
    expect(card('Two tabs of this device'), findsOneWidget);
    // Back up to the pages.
    await tester.scrollUntilVisible(
      find.text('Search lab', skipOffstage: false),
      -300,
      scrollable: find
          .descendant(
            of: find.byType(LabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await app.settle(tester);

    await tap(tester, app, find.text('Search lab'));
    expect(app.location.path, '/app/lab/search');
    expect(DemoWindowFinder.activeId(tester), '/app/lab/search');
    expect(find.byType(SearchLabView), findsOneWidget);

    await app.close(tester);
  });

  testWidgets('a failure armed elsewhere — another tab of the same user — '
      'shows as armed here', (tester) async {
    final app = await open(
      tester,
      armed: {
        'fail_writes': {'status': 401, 'requests': 6},
      },
    );

    await show(tester, app, 'Sign-in expired (401)');
    expect(armedStamp(tester, 'Sign-in expired (401)'), isTrue);
    expect(inCard('Sign-in expired (401)', find.text('ARMED')), findsOneWidget);
    expect(
      inCard('Sign-in expired (401)', find.text('Disarm')),
      findsOneWidget,
    );

    await show(tester, app, 'Server down (503)');
    expect(armedStamp(tester, 'Server down (503)'), isFalse);

    await app.close(tester);
  });

  testWidgets('Disarm on the slow server disarms the delay, and the stamp '
      'follows the server', (tester) async {
    final app = await open(
      tester,
      armed: {
        'delay': {'milliseconds': 6000, 'requests': 1, 'target': 'api'},
      },
    );
    await show(tester, app, 'Slow server');
    expect(armedStamp(tester, 'Slow server'), isTrue);

    await tap(tester, app, inCard('Slow server', find.text('Disarm')));

    final disarm = app.backend.requests.lastWhere(
      (request) => request.method == 'POST',
    );
    expect(disarm.url.path, '/simulate/delay');
    expect(jsonDecode(disarm.body), {'milliseconds': 0, 'requests': 0});
    expect(armedStamp(tester, 'Slow server'), isFalse);
    expect(toast('Disarmed: the server answers at once again'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('arming a failure arms it for this user, and says what to do '
      'next', (tester) async {
    final app = await open(tester);
    await show(tester, app, 'Server down (503)');

    await tap(
      tester,
      app,
      inCard('Server down (503)', find.text('Arm 6 failing writes (503)')),
    );

    expect(app.backend.armed['alice']?['fail_writes'], {
      'status': 503,
      'requests': 6,
    });
    expect(armedStamp(tester, 'Server down (503)'), isTrue);
    expect(toast('Armed: the next 6 writes fail with 503'), findsOneWidget);
    expect(toast('Edit something and press Send now.'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('the connection switch cuts this device off, and the card '
      'says it is armed', (tester) async {
    final app = await open(tester);
    final network = app.session.value.session!.sync.network;
    await show(tester, app, 'No connection');

    await tap(tester, app, inCard('No connection', find.byType(Switch)));
    expect(network.online, isFalse);
    expect(armedStamp(tester, 'No connection'), isTrue);
    expect(inCard('No connection', find.text('Connection is off')), findsOne);

    await tap(tester, app, inCard('No connection', find.byType(Switch)));
    expect(network.online, isTrue);
    expect(armedStamp(tester, 'No connection'), isFalse);

    await app.close(tester);
  });

  testWidgets('the other device needs something to change: without a todo '
      'it says so', (tester) async {
    final app = await open(tester);
    await show(tester, app, 'The server rejects one item (422)');

    await tap(tester, app, find.text('Poison the first todo'));
    expect(toast('Add a todo first'), findsOneWidget);
    expect(app.backend.armed['alice'], isEmpty);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA 2026-09-28 F12: in the dark theme an armed card was the page's
  // near-white ink on the yellow sticker (1.1:1), its "must not happen"
  // pink on yellow.
  testWidgets('in the dark theme an armed card is printed in the sticker\'s '
      'print: its title and its lines read on the yellow', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      themeMode: ThemeMode.dark,
    );
    await app.pump(tester, location: '/app/lab');
    app.session.value.session!.sync.network.online = false;
    await app.settle(tester);
    await show(tester, app, 'No connection');
    expect(armedStamp(tester, 'No connection'), isTrue);

    final fill = AppColors.dark.fill(AppTone.accent);
    for (final text in [
      'No connection',
      'Do this: ',
      'What must not happen: ',
    ]) {
      final rich = tester.widget<RichText>(
        find
            .descendant(
              of: inCard('No connection', find.textContaining(text)).first,
              matching: find.byType(RichText),
            )
            .first,
      );
      final colors = <Color>[];
      rich.text.visitChildren((span) {
        final color = span.style?.color;
        if (color != null) colors.add(color);
        return true;
      });
      final color = colors.isEmpty ? rich.text.style!.color! : colors.first;
      expect(
        contrastRatio(color, fill),
        greaterThanOrEqualTo(4.5),
        reason: '$text: ${contrastRatio(color, fill).toStringAsFixed(2)}:1',
      );
    }

    app.session.value.session!.sync.network.online = true;
    await app.close(tester);
  });

  testWidgets('another device edits a synced todo: the server has the new '
      'priority, and the next pull brings it', (tester) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    final todo = await TestApp.drive(
      tester,
      session.todos.create(title: 'Call Ann', priority: 3),
    );
    await TestApp.drive(tester, session.sync.service.sendNow());
    await app.settleSync(tester);
    await show(tester, app, 'Edited on another device');

    await tap(tester, app, find.text('Another device edits a todo'));
    expect(app.backend.records['todos/${todo.id}']?['priority'], 1);
    expect(
      toast('Another device set the priority of “Call Ann” to P1'),
      findsOneWidget,
    );

    await TestApp.drive(tester, session.sync.service.getChanges());
    await app.settleSync(tester);
    expect(
      (await TestApp.drive(tester, session.todos.getById(todo.id)))!.priority,
      1,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3 left experiment 15 unrun: it signed in the first demo user
  // that was not the reader — alice, whose data is not the reader's to
  // touch. It signs the reader in again: the session closes under the slow
  // sync and opens anew, the same user.
  testWidgets('15 — "Sync slowly and sign in again": the session closes '
      'while the slow sync runs and opens again for the same user; no other '
      'user signs in', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'qa-b');
    await app.pump(tester, location: '/app/lab');
    final before = app.session.value.session!;
    const title = 'Sign in again while a slow sync runs';
    await show(tester, app, title);

    await tap(
      tester,
      app,
      inCard(title, find.text('Sync slowly and sign in again')),
    );
    await app.settle(tester);
    await tester.pump(const Duration(seconds: 1));

    final after = app.session.value.session;
    expect(after, isNotNull);
    expect(after!.userId, 'qa-b');
    expect(identical(after, before), isFalse, reason: 'a new session');
    expect(app.backend.tokens.values.toSet(), {'qa-b'});
    // The todo made before the switch reached the server, as qa-b's.
    expect(
      app.backend.records.values.where(
        (record) =>
            record['user_id'] == 'qa-b' &&
            '${record['title']}'.startsWith('On its way'),
      ),
      hasLength(1),
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('a phone at 320 wide shows the lab without an overflow', (
    tester,
  ) async {
    final app = await open(tester, screen: TestScreen.narrow);
    await show(tester, app, 'Slow server');

    expect(tester.takeException(), isNull);
    expect(find.byType(AppCard), findsWidgets);

    await app.close(tester);
  });
}
