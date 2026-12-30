/// The native variants the demo keeps beside its web ones, reached on an
/// iPhone simulator or an Android emulator and doing their job there:
///
/// - `live_feed_socket_native.dart` — the live feed over dart:io's socket
///   (`IOWebSocketChannel`, client pings): another device's change wakes a
///   pull; in the background the socket closes, and back it opens again;
/// - `sync_leadership_native.dart` — a phone has one tab: it leads;
/// - `page_focus_native.dart` — no browser page to hold the focus: the app
///   never takes it back, and nothing moves it while the app is away.
///
/// The trips need the Mac (`tool/simulator_host.dart`); without it the
/// tests say what they could not do.
library;

import 'dart:async';
import 'dart:ui' show ViewFocusEvent;

import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/design/design.dart' show AppPageFocus;
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/data/live_feed_socket.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sync_socket_wake_listener/sync_socket_wake_listener.dart';
import 'package:web_socket_channel/io.dart';

import 'support/on_device.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  DemoConnectivity.install();

  testWidgets('the live feed over the native socket: a change elsewhere wakes a pull; '
      'away, the socket closes, and back it opens and catches up', (tester) async {
    // What the feed opens its socket with, here: the native variant.
    final socket = openLiveFeedSocket(
      backend.replace(scheme: 'ws', path: '/ws'),
    );
    unawaited(socket.ready.then((_) {}, onError: (Object _) {}));
    unawaited(socket.sink.close());
    expect(socket, isA<IOWebSocketChannel>());

    final user = testUser('ios-e');
    final lifecycle = LifecycleTape();
    addTearDown(lifecycle.close);
    final session = await openSession(user);
    addTearDown(session.close);
    final link = <(WakeLinkState, DateTime)>[];
    void heardLink() =>
        link.add((session.sync.link.value.state, DateTime.now()));
    session.sync.link.addListener(heardLink);
    addTearDown(() => session.sync.link.removeListener(heardLink));
    // The app's default, said again: the feed on.
    await session.sync.live.setEnabled(enabled: true);
    final connected = await eventually(
      () => session.sync.link.value.state == WakeLinkState.connected,
    );
    expect(connected, isTrue, reason: 'the feed connects over ws://');
    await eventually(() => idle(session));

    final other = await OtherDevice.of(user);
    final stamp = runStamp();
    final wrote = DateTime.now();
    await other.seedTags('live-$stamp', 3);
    final woke = await runOf(session, SyncService.liveUpdateRun, after: wrote);
    if (woke == null) {
      // What the feed and the sync did instead, for the report.
      session.sync.runs.flush();
      say(
        'No live update. The sync log since the write: '
        '${[for (final entry in session.sync.log.value)
          if (!entry.timestamp.isBefore(wrote)) entry.message].join(' | ')}. '
        'The runs: ${[for (final run in session.sync.runs.value.runs) '${run.what ?? run.trigger.name} ${run.startedAt.toIso8601String()} ${run.running ? 'running' : 'news ${run.counts.news}'}'].join('; ')}. '
        'The link: ${session.sync.link.value.state.name} '
        '(${session.sync.link.value.reason ?? 'no reason'}).',
      );
    }
    say(
      'The feed: ${socket.runtimeType} from openLiveFeedSocket; connected '
      '(${session.sync.live.value.description}); the other device wrote 3 '
      'tags: ${described(woke, SyncService.liveUpdateRun)} '
      '${woke == null ? '' : 'in ${woke.startedAt.difference(wrote).inMilliseconds} ms'}.',
    );
    expect(woke, isNotNull);
    expect(woke!.counts.news, 3);

    final mac = MacSide.configured;
    if (mac == null) {
      say('No trip: ${MacSide.missing}');
      return;
    }
    final left = DateTime.now();
    final trip = await mac.trip(
      away: const Duration(seconds: 6),
      writeAfter: const Duration(seconds: 2),
      write: other.seedTagsRequest('away-live-$stamp', 1),
    );
    final hidden = await lifecycle.reached(
      AppLifecycleState.hidden,
      after: left,
    );
    final back = await lifecycle.reached(
      AppLifecycleState.inactive,
      after: hidden,
    );
    await mac.steps(trip);
    final again = await eventually(
      () => session.sync.link.value.state == WakeLinkState.connected,
    );
    final caughtUp = await runOf(
      session,
      SyncService.backOnScreenRun,
      after: hidden,
    );
    final feedCatchUp = await runOf(
      session,
      SyncService.catchUpRun,
      after: back,
    );
    final tag = await (session.db.select(
      session.db.tags,
    )..where((t) => t.id.equals('away-live-$stamp-1'))).getSingleOrNull();
    final whileAway = [
      for (final (state, at) in link)
        if (!at.isBefore(hidden!) && at.isBefore(back!)) state.name,
    ];
    final afterwards = [
      for (final (state, at) in link)
        if (!at.isBefore(back!)) state.name,
    ];
    say(
      'A trip behind $otherApp (${lifecycle.since(left).join(' → ')}): the '
      'link while away ${whileAway.isEmpty ? '(no change)' : whileAway.join(' → ')}, '
      'after ${afterwards.join(' → ')}; '
      '${described(caughtUp, SyncService.backOnScreenRun)}; '
      '${described(feedCatchUp, SyncService.catchUpRun)}; the tag written '
      'while away is ${tag == null ? 'not here' : 'here'}.',
    );
    expect(hidden, isNotNull);
    expect(
      whileAway,
      contains(WakeLinkState.off.name),
      reason: 'the socket closes while the app is away',
    );
    expect(again, isTrue, reason: 'and opens again when it is back');
    expect(caughtUp, isNotNull);
    expect(caughtUp!.failed, isFalse, reason: '${caughtUp.error}');
    expect(tag, isNotNull);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('sync leadership on a phone: one tab, and it leads', (
    tester,
  ) async {
    final user = testUser('ios-e');
    final leadership = acquireSyncLeadership(
      'docs_example.sync.${testDevice.id}.$user',
    );
    addTearDown(leadership.close);
    final session = await openSession(user);
    addTearDown(session.close);
    final service = session.sync.service;
    await service.setAutoSync(
      const AutoSyncSettings(enabled: true, interval: Duration(minutes: 1)),
    );
    addTearDown(() => service.setAutoSync(AutoSyncSettings.off));

    say(
      'Leadership: ${leadership.runtimeType}, leads '
      '${leadership.leads.value}; the session follows another tab: '
      '${service.value.follower}; its automatic sync is armed: '
      '${service.value.autoSyncStartedAt != null}.',
    );
    expect(leadership, isA<SoleSyncLeadership>());
    expect(leadership.leads.value, isTrue);
    expect(service.value.follower, isFalse);
    expect(service.value.autoSyncStartedAt, isNotNull);
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets(
    'page focus on a phone: the app never takes the focus back, and a trip '
    'to the background moves nothing',
    (tester) async {
      expect(AppPageFocus.debugHas, isNull);
      expect(AppPageFocus.has, isFalse);

      final field = FocusNode(debugLabel: 'the field');
      addTearDown(field.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: TextField(focusNode: field, autofocus: true)),
        ),
      );
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, field);

      final mac = MacSide.configured;
      if (mac == null) {
        say('Page focus: has ${AppPageFocus.has}; no trip: ${MacSide.missing}');
        return;
      }
      final moves = <String>[];
      void moved() =>
          moves.add('${FocusManager.instance.primaryFocus?.debugLabel}');
      FocusManager.instance.addListener(moved);
      addTearDown(() => FocusManager.instance.removeListener(moved));
      final views = _ViewFocusTape();
      addTearDown(views.close);
      final lifecycle = LifecycleTape();
      addTearDown(lifecycle.close);

      final left = DateTime.now();
      final trip = await mac.trip(away: const Duration(seconds: 5));
      await lifecycle.reached(AppLifecycleState.resumed, after: left);
      await mac.steps(trip);
      await tester.pump();

      say(
        'Page focus: has ${AppPageFocus.has}; a trip behind $otherApp '
        '(${lifecycle.since(left).join(' → ')}): the view focus events '
        '${views.events.isEmpty ? 'none' : views.events.join(', ')}; the '
        'focus moved ${moves.isEmpty ? 'never' : moves.join(' → ')}; it is on '
        '${FocusManager.instance.primaryFocus?.debugLabel}.',
      );
      expect(moves, isEmpty);
      expect(FocusManager.instance.primaryFocus, field);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

/// The view focus events the binding hears — the platform's word that the
/// app's view gained or lost the focus.
final class _ViewFocusTape with WidgetsBindingObserver {
  new() {
    WidgetsBinding.instance.addObserver(this);
  }

  final List<String> events = [];

  @override
  void didChangeViewFocus(ViewFocusEvent event) =>
      events.add('${event.state.name} (${event.direction.name})');

  void close() => WidgetsBinding.instance.removeObserver(this);
}
