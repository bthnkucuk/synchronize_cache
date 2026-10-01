import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_catalogue.dart';
import 'package:docs_example/features/cases/views/cases_lab_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/sync_log/views/sync_run_sheet_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart'
    show WakeLinkState;

import '../../helpers/docs_bundle.dart';
import '../../helpers/fake_backend.dart';
import '../../helpers/fake_network.dart';
import '../../helpers/socket_io_test_server.dart';
import '../../helpers/test_app.dart';

/// The Cases page, `/app/lab/cases`: the catalogue of cases — every feature
/// of the sync packages, family by family — whose runnable cases have their
/// own buttons, and the rest the way to where they run. `docs/cases.md`
/// tells the same, case by case.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  test('every case of the catalogue has its entry in docs/cases.md, in the '
      'same order', () {
    final headings = [
      for (final line in File('assets/docs/cases.md').readAsLinesSync())
        if (line.startsWith('### ')) line.substring(4),
    ];
    expect(headings, [for (final sync in syncCases) sync.heading]);
    expect({
      for (final sync in syncCases) sync.id,
    }, hasLength(syncCases.length));
  });

  /// `docs/cases.md`, entry by entry: each case's heading, the heading of
  /// the family it sits under, and its text.
  ({Map<String, String> family, Map<String, String> entry}) casesPage() {
    final family = <String, String>{};
    final entry = <String, String>{};
    String? section;
    String? heading;
    for (final line in File('assets/docs/cases.md').readAsLinesSync()) {
      if (line.startsWith('## ')) {
        section = line.substring(3);
        heading = null;
      } else if (line.startsWith('### ')) {
        heading = line.substring(4);
        family[heading] = section!;
        entry[heading] = '';
      } else if (heading != null) {
        entry[heading] = '${entry[heading]}$line\n';
      }
    }
    return (family: family, entry: entry);
  }

  test('every case sits under the heading of its family in docs/cases.md', () {
    final page = casesPage();
    for (final sync in syncCases) {
      expect(page.family[sync.heading], sync.family.title, reason: sync.id);
    }
  });

  test('every API a case of the catalogue names is named in its entry in '
      'docs/cases.md', () {
    final page = casesPage();
    // `SyncWriter.forTable`, `onWakeEvent`, `RestTransport` — a qualified
    // name, or one with a capital after its first letter; SQL keywords and
    // header names (`DEFERRABLE`, `X-Force-Update`) are not looked for.
    final word = RegExp(r'[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*');
    bool isSymbol(String name) =>
        name.contains(RegExp('[a-z]')) &&
        (name.contains('.') || name.substring(1).contains(RegExp('[A-Z]')));
    for (final sync in syncCases) {
      final entry = page.entry[sync.heading]!;
      for (final match in word.allMatches(sync.api)) {
        final name = match[0]!;
        if (!isSymbol(name)) continue;
        expect(
          entry,
          contains(
            RegExp('(?<![A-Za-z0-9_])${RegExp.escape(name)}(?![A-Za-z0-9_])'),
          ),
          reason: '${sync.id} names $name',
        );
      }
    }
  });

  Future<TestApp> open(WidgetTester tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/lab/cases');
    // Tall, so the lazy list builds every case.
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    return app;
  }

  Finder inCases(Finder finder) =>
      find.descendant(of: find.byType(CasesLabView), matching: finder);

  Finder inCase(String id, Finder finder) =>
      find.descendant(of: find.byKey(ValueKey('case $id')), matching: finder);

  Future<void> press(WidgetTester tester, TestApp app, Finder button) async {
    await tester.ensureVisible(button);
    await tester.tap(button);
    await app.settleSync(tester);
  }

  testWidgets('it lists every family and every case; the runnable ones have '
      'their buttons, the others the way to where they run', (tester) async {
    final app = await open(tester);

    // Each family's head ("Search" is also where two cases run).
    for (final family in CaseFamily.values) {
      expect(
        inCases(find.text(family.title)),
        findsAtLeastNWidgets(1),
        reason: family.title,
      );
    }
    for (final sync in syncCases) {
      expect(
        find.byKey(ValueKey('case ${sync.id}')),
        findsOneWidget,
        reason: sync.id,
      );
    }
    expect(inCase('C3', find.text('Rename here')), findsOneWidget);
    expect(inCase('C5', find.text('2 h behind')), findsOneWidget);
    expect(inCase('C6', find.text('Another device +2')), findsOneWidget);
    expect(inCase('C7', find.text('Lab · experiment 9')), findsOneWidget);
    expect(inCase('P4', find.text('Sync scenarios · K1-13')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('serverWins from the page: set up, rename here, the other device '
      'renames it, Send now — the server\'s name stays, and the last run says '
      'why', (tester) async {
    final app = await open(tester);
    final session = app.session.value.session!;

    await press(tester, app, inCases(find.text('Set up the cases')));
    expect(
      await TestApp.drive(tester, session.db.select(session.db.tags).get()),
      hasLength(3),
    );
    await press(tester, app, inCase('C3', find.text('Rename here')));
    await press(
      tester,
      app,
      inCase('C3', find.text('Another device renames it')),
    );
    await press(tester, app, inCase('C3', find.text('Send now')));

    final tag = await TestApp.drive(
      tester,
      session.db.select(session.db.tags).get(),
    ).then((tags) => tags.singleWhere((tag) => tag.id == 'tag-alice-work'));
    expect(tag.name, 'team');
    final run = session.sync.runs.value.runs.first;
    final op = run.operations.single;
    expect(op.strategy, ConflictStrategy.serverWins);
    expect(op.outcome, SyncOpOutcome.resolved);
    // QA round 3's N5: the record was headed with the name this device
    // sent and the conflict dropped ("office"); it names what was kept.
    expect(op.title, 'team');

    await press(tester, app, inCase('C3', find.text('Open the last run')));
    expect(find.byType(SyncRunSheetView), findsOneWidget);
    expect(
      find.text("Conflict — the Lab's other device's version kept"),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(SyncRunSheetView),
        matching: find.text('office'),
      ),
      findsNothing,
      reason: 'the dropped name heads nothing',
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 4's N29 and N33 on the Cases page: after the set-up (three
  // tags of this device's, sent), L2's burst of five pulled "8 received";
  // and the burst's tags, seeded without a colour, read "color: yellow →
  // (empty)" at every full resync.
  testWidgets('L2 after the set-up: the burst writes whole tags, and the next '
      'pull says 5 received and the set-up\'s 6 own changes back', (
    tester,
  ) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    await press(tester, app, inCases(find.text('Set up the cases')));

    await press(
      tester,
      app,
      inCase('L2', find.text('Another device makes 5 changes')),
    );
    final burst = [
      for (final MapEntry(:key, :value) in app.backend.records.entries)
        if (key.startsWith('tags/burst-')) value,
    ];
    expect(burst, hasLength(5));
    expect(
      burst.map((tag) => tag['color']),
      everyElement('yellow'),
      reason: 'a tag as the app writes one',
    );

    // Every kind's pull: the set-up's records of this device's come back
    // with it — three tags, the preferences, the book, the tally (QA's
    // live update pulled the tags alone: 5 and 3).
    await TestApp.drive(tester, session.sync.service.getChanges());
    await app.settleSync(tester);
    final run = session.sync.runs.value.runs.first;
    expect(run.counts.news, 5);
    expect(run.counts.echoes, 6);
    expect(
      session.sync.service.value.lastSync!.headline,
      startsWith('Get changes — 0 sent, 5 received, 6 own changes back,'),
    );

    // A full resync reads them all again, and tells no change of them.
    await TestApp.drive(tester, session.sync.service.fullResync());
    await app.settleSync(tester);
    final resync = session.sync.runs.value.runs.first;
    expect(resync.fullResync, isNotNull);
    expect([
      for (final op in resync.operations)
        if (op.direction == SyncOpDirection.pull &&
            op.entityId.startsWith('burst-'))
          storyOf(op, resync).headline,
    ], everyElement('Already as the server has it'));

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  /// Pumps — the fake clock and the real event loop, where the databases
  /// answer — until [done] holds.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await TestApp.realTurn(tester);
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(done(), isTrue, reason: 'timed out');
  }

  /// The tags of the signed-in user on this device whose name starts with
  /// [prefix].
  Future<List<Tag>> tagsNamed(
    WidgetTester tester,
    Session session,
    String prefix,
  ) async => [
    for (final tag in await TestApp.drive(
      tester,
      session.db.select(session.db.tags).get(),
    ))
      if (tag.name.startsWith(prefix)) tag,
  ];

  // Round H, case L4: the wake listener's AppLifecycleSyncHandler, which the
  // demo did not wire (X1).
  testWidgets('L4: the app taken away and back through the binding — the '
      "Lab's other device's tag arrives with the run named \"Back on "
      'screen"', (tester) async {
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      followLifecycle: true,
    );
    await app.pump(tester, location: '/app/lab/cases');
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    final session = app.session.value.session!;
    expect(
      inCase('L4', find.textContaining('another browser tab and back')),
      findsOneWidget,
    );

    final button = inCase('L4', find.text('Take the app away and back'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await pumpUntil(
      tester,
      () =>
          session.sync.service.value.lastSync?.what ==
          SyncService.backOnScreenRun,
    );
    await app.settleSync(tester);

    expect(
      await tagsNamed(tester, session, 'While the app was away'),
      hasLength(1),
    );
    final run = session.sync.runs.value.runs.firstWhere(
      (run) => run.what == SyncService.backOnScreenRun,
    );
    expect(run.counts.news, 1);
    expect(tester.binding.lifecycleState, AppLifecycleState.resumed);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // Round H, case L5: the wake listener's NetworkSyncHandler (X1).
  testWidgets('L5: the network dropped and brought back — the demo\'s '
      'platform — and the run named "The network is back" brings the Lab\'s '
      'other device\'s tag', (tester) async {
    installDemoNetwork();
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      connectivity: Connectivity(),
    );
    await app.pump(tester, location: '/app/lab/cases');
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    final session = app.session.value.session!;
    expect(
      inCase('L5', find.textContaining('not the Lab\'s airplane switch')),
      findsOneWidget,
    );

    final button = inCase(
      'L5',
      find.text('Drop the network and bring it back'),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await pumpUntil(
      tester,
      () =>
          session.sync.service.value.lastSync?.what ==
          SyncService.networkBackRun,
    );
    await app.settleSync(tester);

    expect(
      await tagsNamed(tester, session, 'While the network was down'),
      hasLength(1),
    );
    final run = session.sync.runs.value.runs.firstWhere(
      (run) => run.what == SyncService.networkBackRun,
    );
    expect(run.counts.news, 1);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // The socket.io round, case L6: the wake listener's SocketIoWakeChannel
  // (X1's last package row), against the backend's own socket.io feed served
  // over the backend in memory.
  testWidgets('L6: the Lab\'s other device writes a reading while /ws is off '
      'for the moment — the wake that brings it is socket.io\'s, the run '
      'named "Live update (socket.io)"', (tester) async {
    // The socket goes through dart:io's HttpClient, which the test binding
    // answers with a 400; given back after the test.
    final mocked = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = mocked);
    final backend = FakeBackend();
    final server = (await tester.runAsync(
      () => SocketIoTestServer.start(backend),
    ))!;
    addTearDown(() => tester.runAsync(server.close));
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      backend: backend,
      backendUrl: server.url,
      socketIo: true,
    );
    await app.pump(tester, location: '/app/lab/cases');
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    final session = app.session.value.session!;
    final service = session.sync.service;
    expect(
      inCase('L6', find.textContaining('socket.io, not /ws')),
      findsOneWidget,
    );
    // The device's first sync — a full resync — and the feed connected,
    // with its catch-up after it.
    await TestApp.drive(tester, service.sync(announce: false));
    await pumpUntil(
      tester,
      () => service.socketIo?.link.value.state == WakeLinkState.connected,
    );
    await pumpUntil(
      tester,
      () => service.value.lastSync?.what == SyncService.socketIoCatchUpRun,
    );

    final button = inCase('L6', find.text('Another device writes a reading'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await pumpUntil(
      tester,
      () => service.value.lastSync?.what == SyncService.socketIoUpdateRun,
    );
    await app.settleSync(tester);

    final readings = await TestApp.drive(
      tester,
      session.db.select(session.db.readings).get(),
    );
    expect([for (final reading in readings) reading.deviceId], ['LAB']);
    final run = session.sync.runs.value.runs.firstWhere(
      (run) => run.what == SyncService.socketIoUpdateRun,
    );
    expect(run.counts.news, 1);
    expect(runTitle(run), 'Live update (socket.io)');
    expect(service.live.enabled, isFalse, reason: 'off in the test app');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
    // Closing its socket, dart:io waits up to 5 s for the server's close
    // frame, on the fake clock.
    await TestApp.realTurn(tester);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets("lastWriteWins: the other device turns 25 pages from the "
      "server's page — this device's unsent pages are not there (QA round "
      "3's N2: it turned them from this device's, 'here: 10 server: 35')", (
    tester,
  ) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    await press(tester, app, inCases(find.text('Set up the cases')));
    final book = 'progress/${session.cases.bookId}';
    expect(app.backend.records[book]?['page'], 0);

    await press(tester, app, inCase('C5', find.text('Read 10 pages here')));
    await press(
      tester,
      app,
      inCase('C5', find.text('Another device turns 25 pages')),
    );
    expect(app.backend.records[book]?['page'], 25);
    await press(
      tester,
      app,
      inCase('C5', find.text('Another device turns 25 pages')),
    );
    expect(app.backend.records[book]?['page'], 50, reason: 'as QA round 2 saw');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets("the clientWins case edits this device's preferences in a sheet "
      'of its own, each pick written at once', (tester) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    await press(tester, app, inCases(find.text('Set up the cases')));

    await press(tester, app, inCase('C4', find.text('Edit here')));
    expect(app.location.path, '/app/lab/cases/preferences');
    await tester.tap(find.text('dark'));
    await app.settle(tester);

    final preference = await TestApp.drive(
      tester,
      session.db.select(session.db.preferences).getSingle(),
    );
    expect(preference.theme, 'dark');
    expect(preference.id, 'prefs-alice-a');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets("clientWins: once the other device changed them, the hint says "
      'the change here comes first — made after, it is based on the other '
      "device's, which live updates bring, and nothing conflicts", (
    tester,
  ) async {
    final app = await open(tester);
    await press(tester, app, inCases(find.text('Set up the cases')));

    await press(
      tester,
      app,
      inCase('C4', find.text('Another device changes them')),
    );

    expect(
      find.textContaining('forces the preferences you changed here first'),
      findsOneWidget,
    );
    expect(find.textContaining('Change a preference here, and'), findsNothing);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets("the lastWriteWins case sets how far this device's clock is "
      'off', (tester) async {
    final app = await open(tester);
    final session = app.session.value.session!;

    await tester.ensureVisible(inCase('C5', find.text('2 h behind')));
    await tester.tap(inCase('C5', find.text('2 h behind')));
    await app.settle(tester);

    expect(session.cases.clockSkew, const Duration(hours: -2));

    await app.close(tester);
  });

  testWidgets('at 320 wide with text at 1.5× nothing overflows', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(
      tester,
      location: '/app/lab/cases',
      screen: TestScreen.narrow,
    );
    tester.view.physicalSize = const Size(320, 30000);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await app.settle(tester);

    expect(tester.takeException(), isNull);
    // Down to the last case, every one laid out on the way.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('case X1')),
      2000,
      scrollable: find
          .descendant(
            of: find.byType(CasesLabView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await app.settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('case X1')), findsOneWidget);

    await app.close(tester);
  });

  testWidgets("the Lab's Cases card opens the catalogue in a tab", (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/lab');

    await tester.tap(find.text('Cases — every feature, one runnable example'));
    await app.settle(tester);

    expect(app.location.path, '/app/lab/cases');
    expect(find.byType(CasesLabView), findsOneWidget);

    await app.close(tester);
  });
}
