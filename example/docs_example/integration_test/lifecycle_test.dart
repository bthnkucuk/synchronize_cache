/// The app's lifecycle for real, on an iPhone simulator or an Android
/// emulator: the app behind another app — Safari, the launcher — while the
/// Lab's other device writes, then back: what the engine reports from
/// `sceneDidEnterBackground` and friends on iOS, from the activity's
/// `onPause` / `onStop` / `onResume` on Android, where the web round had the
/// page's `visibilitychange`. Case L4 on a phone, through the platform
/// instead of the binding.
///
/// The trip needs the Mac (`tool/simulator_host.dart`): nothing inside the
/// app can put another app in front of it and bring it back.
///
///     fvm dart run tool/simulator_host.dart --udid <udid>
///     fvm flutter test integration_test/lifecycle_test.dart -d <udid> \
///       --dart-define=SIMULATOR_HOST=http://localhost:<port>
///
/// On Android the trip is longer (14 s): the system freezes a cached app
/// about 10 s after it left, where iOS suspends one at once — the
/// heartbeats show both.
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show AppLifecycleState;

import 'package:docs_example/core/app_away.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync/model/auto_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'support/on_device.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // As bootstrap does: the demo's network over the plugin's.
  DemoConnectivity.install();
  if (MacSide.configured == null) {
    say('The trip is skipped: ${MacSide.missing}');
  }

  testWidgets(
    'behind another app the automatic sync waits; back on screen one '
    'catch-up brings what the other device wrote meanwhile',
    (tester) async {
      final mac = MacSide.configured!;
      final user = testUser('ios-b');
      // Before the session: the tape hears every state first, with the time
      // the platform said it, and the session's handlers after it.
      // What the session's handler made of `hidden` — the countdown — is
      // read once they all heard it.
      SyncService? sessionService;
      DateTime? countdownWhenHidden;
      var heardHidden = false;
      final lifecycle = LifecycleTape(
        onState: (state) {
          if (state != AppLifecycleState.hidden || heardHidden) return;
          heardHidden = true;
          scheduleMicrotask(
            () => countdownWhenHidden = sessionService?.value.autoSyncStartedAt,
          );
        },
      );
      addTearDown(lifecycle.close);
      final session = await openSession(user);
      addTearDown(session.close);
      final service = sessionService = session.sync.service;
      // Only the catch-up may bring the other device's change, as case L4's
      // button has it: the feed would wake a pull of its own.
      await session.sync.live.setEnabled(enabled: false);
      // Often enough that an automatic sync left running would show in the
      // moment the app's code still runs in the background.
      const every = Duration(milliseconds: 300);
      await service.setAutoSync(
        const AutoSyncSettings(enabled: true, interval: every),
      );
      addTearDown(() => service.setAutoSync(AutoSyncSettings.off));

      final calls = CallTape(session);
      addTearDown(calls.close);
      // When the app's code ran at all: iOS suspends an app in the
      // background, Android freezes a cached one, and a timer then fires
      // for nobody.
      final beats = <DateTime>[];
      final heart = Timer.periodic(
        const Duration(milliseconds: 100),
        (_) => beats.add(DateTime.now()),
      );
      addTearDown(heart.cancel);

      // On screen, the automatic sync runs.
      final onScreen = DateTime.now();
      expect(
        await eventually(
          () => calls.count(SyncService.autoSyncRun) >= 3,
          timeout: const Duration(seconds: 10),
        ),
        isTrue,
        reason: 'the automatic sync every 300 ms, on screen',
      );

      final other = await OtherDevice.of(user);
      final prefix = 'away-${runStamp()}';
      final left = DateTime.now();
      final trip = await mac.trip(
        away: Duration(seconds: Platform.isAndroid ? 14 : 8),
        writeAfter: const Duration(seconds: 3),
        write: other.seedTagsRequest(prefix, 1),
      );

      final hidden = await lifecycle.reached(
        AppLifecycleState.hidden,
        after: left,
      );
      expect(
        hidden,
        isNotNull,
        reason: '$otherApp in front: the app is hidden',
      );
      final paused = await lifecycle.reached(
        AppLifecycleState.paused,
        after: left,
      );
      // Back on screen is the first `inactive` after the app was paused:
      // the scene in the foreground again, not yet active — on screen, as
      // the handler counts it.
      final back = await lifecycle.reached(
        AppLifecycleState.inactive,
        after: paused ?? hidden,
      );
      final resumed = await lifecycle.reached(
        AppLifecycleState.resumed,
        after: back ?? hidden,
      );
      expect(back, isNotNull, reason: 'the app back in front');
      expect(resumed, isNotNull, reason: 'and active');
      final steps = await mac.steps(trip);
      final wrote = steps.firstWhere(
        (step) => step.step == 'the other device wrote',
      );

      final run = await runOf(
        session,
        SyncService.backOnScreenRun,
        after: hidden,
      );
      final tag = await (session.db.select(
        session.db.tags,
      )..where((t) => t.id.equals('$prefix-1'))).getSingleOrNull();
      final restarted = await eventually(
        () => service.value.autoSyncStartedAt != null,
      );
      final afterwards = await eventually(
        () => calls
            .between(resumed!, DateTime.now())
            .contains(SyncService.autoSyncRun),
        timeout: const Duration(seconds: 5),
      );

      final away = calls.between(hidden!, back!);
      final ranAway = [
        for (final beat in beats)
          if (beat.isAfter(hidden) && beat.isBefore(back)) beat,
      ];
      // The longest the app's code did not run while off screen.
      var gap = Duration.zero;
      for (var i = 1; i < ranAway.length; i++) {
        final between = ranAway[i].difference(ranAway[i - 1]);
        if (between > gap) gap = between;
      }
      final backOnScreen = calls.calls
          .where((call) => call.$1 == SyncService.backOnScreenRun)
          .map((call) => call.$2)
          .firstOrNull;
      say(
        'Trip: ${lifecycle.since(left).join(' → ')}; hidden at '
        '${hidden.toIso8601String()}, paused '
        '${paused == null ? 'never' : 'at ${paused.toIso8601String()}'}, '
        'back (inactive) at ${back.toIso8601String()}, resumed at '
        '${resumed!.toIso8601String()} '
        '(${back.difference(hidden).inMilliseconds} ms off screen).',
      );
      say('The Mac: ${steps.join('; ')}.');
      say(
        'Off screen: the countdown at hidden was '
        '${countdownWhenHidden == null ? 'cleared' : 'still running'}; the '
        "app's code ran ${ranAway.length} heartbeats of 100 ms "
        '${ranAway.isEmpty ? '' : '(${ranAway.first.toIso8601String()} … ${ranAway.last.toIso8601String()}) '}'
        '${gap > const Duration(seconds: 1) ? 'and did not run for ${gap.inMilliseconds} ms in between — ${Platform.isAndroid ? 'frozen' : 'suspended'}' : 'throughout (no gap over ${gap.inMilliseconds} ms)'}; '
        'calls off screen: ${away.isEmpty ? 'none' : away.join(', ')}.',
      );
      say(
        'Back: "Back on screen" started at '
        '${backOnScreen?.toIso8601String() ?? 'never'} — '
        '${described(run, SyncService.backOnScreenRun)}; the tag '
        '$prefix-1 is ${tag == null ? 'not here' : 'here'}; the automatic '
        'sync ${restarted ? 'started again' : 'did not start again'}'
        '${afterwards ? ' and ran' : ''}; "Back on screen" calls: '
        '${calls.count(SyncService.backOnScreenRun)}; automatic syncs on '
        'screen before the trip: '
        '${calls.between(onScreen, left).where((what) => what == SyncService.autoSyncRun).length}.',
      );

      expect(wrote.ok, isTrue, reason: 'the other device wrote: $wrote');
      expect(
        wrote.at.isAfter(hidden) && wrote.at.isBefore(back),
        isTrue,
        reason: 'the other device wrote while the app was away',
      );
      expect(countdownWhenHidden, isNull, reason: 'the countdown cleared');
      expect(away, isEmpty, reason: 'nothing syncs while the app is away');
      expect(run, isNotNull, reason: 'a run named "Back on screen"');
      expect(run!.failed, isFalse, reason: '${run.error}');
      expect(run.counts.news, greaterThanOrEqualTo(1));
      expect(tag, isNotNull);
      expect(
        calls.count(SyncService.backOnScreenRun),
        1,
        reason:
            'one catch-up for one trip: the inactive steps on the way out and '
            'back cost nothing more',
      );
      expect(backOnScreen!.isBefore(back), isFalse);
      expect(restarted, isTrue, reason: 'the automatic sync starts again');
      expect(afterwards, isTrue, reason: 'and runs');
    },
    skip: MacSide.configured == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  testWidgets(
    'a glance away — inactive, and back — costs nothing on the device',
    (tester) async {
      // A real `inactive` alone (Control Center, the app switcher, a call;
      // Android's notification shade) takes a hand on the device; the
      // binding is the same door the platform's report goes through.
      final user = testUser('ios-b');
      final session = await openSession(user);
      addTearDown(session.close);
      final service = session.sync.service;
      await session.sync.live.setEnabled(enabled: false);
      await service.setAutoSync(
        const AutoSyncSettings(enabled: true, interval: Duration(minutes: 1)),
      );
      addTearDown(() => service.setAutoSync(AutoSyncSettings.off));
      final timer = service.value.autoSyncStartedAt;
      final calls = CallTape(session);
      addTearDown(calls.close);

      await glanceAway();
      await Future<void>.delayed(const Duration(milliseconds: 500));

      say(
        'A glance away (inactive, resumed): ${calls.calls.length} calls; the '
        "automatic sync's timer "
        '${service.value.autoSyncStartedAt == timer ? 'kept' : 'not kept'}.',
      );
      expect(calls.calls, isEmpty);
      expect(service.value.autoSyncStartedAt, timer);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}
