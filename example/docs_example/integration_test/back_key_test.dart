/// Android's back key on the emulator, pressed as the device's own key
/// (`adb shell input keyevent KEYCODE_BACK`, from the Mac's side): the app
/// as `main` starts it, the demo opened from Home and a docs page opened
/// from Home each go back to Home, and — the demo's user signed in — a todo
/// in a tab of its own goes back to the list, and a sheet over the demo
/// with the keyboard up takes three backs: the keyboard, the sheet, the
/// demo. The app stays in front throughout.
///
/// Android 16 asks an app for back only while the app said it takes one
/// (predictive back, an app targeting API 36); before the Android round's
/// fix (A2) the system took the app away from the demo and from a docs page
/// instead. Back is not pressed at Home: there the system takes the app
/// away — and finishes it, since `flutter test` started it (`am start`, not
/// the launcher), and the test with it.
///
///     fvm dart run tool/simulator_host.dart --platform android \
///       --serial emulator-5554
///     fvm flutter test integration_test/back_key_test.dart \
///       -d emulator-5554 --dart-define=SIMULATOR_HOST=http://10.0.2.2:<port> \
///       --dart-define=BACKEND_URL=http://10.0.2.2:8080
///
/// iOS has no back key: skipped there, and without the Mac's side.
library;

import 'dart:io' show Platform;
import 'dart:ui';

import 'package:docs_example/bootstrap.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/on_device.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    "Android's back key: the demo and a docs page go back to Home; a sheet "
    'over the demo takes the keyboard, the sheet, then the demo',
    (tester) async {
      final mac = MacSide.configured!;
      // The app's error hooks would keep what fails from the test: the
      // test framework's go back once the app has set its own.
      final onFlutterError = FlutterError.onError;
      final onPlatformError = PlatformDispatcher.instance.onError;
      await bootstrap();
      FlutterError.onError = onFlutterError;
      PlatformDispatcher.instance.onError = onPlatformError;
      await _until(tester, () => find.textContaining('Read locally'));
      await _until(tester, () => DI.session.isReady);
      final lifecycle = LifecycleTape();
      addTearDown(lifecycle.close);
      final started = DateTime.now();
      final steps = <String>[];
      String where() => '${DI.coordinator.currentUri}';

      /// Back, as the device's own key; where the app is afterwards.
      Future<String> back(String what) async {
        final before = where();
        final key = await mac.key('KEYCODE_BACK');
        await _settle(tester);
        final after = where();
        steps.add('$what: $before → $after${key.ok ? '' : ' (${key.detail})'}');
        return DI.coordinator.currentUri.path;
      }

      // The demo, opened from Home.
      await tester.tap(find.text('Try the demo'));
      await _until(tester, () => DI.coordinator.currentUri.path != '/');
      await _settle(tester);
      expect(await back('the demo opened from Home'), '/');

      // A docs page, opened from Home.
      await tester.tap(find.text('Quick start'));
      await _until(
        tester,
        () => DI.coordinator.currentUri.path == '/docs/quick-start',
      );
      await _settle(tester);
      expect(await back('a docs page opened from Home'), '/');

      // A sheet over the demo, the keyboard up — as the demo's user.
      final user = DI.session.value.userId;
      var keyboard = 'no sheet: nobody signed in on device A';
      if (user != null) {
        await tester.tap(find.text('Try the demo'));
        await _until(
          tester,
          () => find.widgetWithText(FloatingActionButton, 'New todo'),
        );
        await _settle(tester);
        // A todo in a tab of its own — the tour's, when it ran before — goes
        // back to the list, as its head's arrow does.
        final todo = find.textContaining('Oat milk from the phone');
        if (todo.evaluate().isNotEmpty) {
          await tester.tap(todo.first);
          await _until(
            tester,
            () => DI.coordinator.currentUri.path.startsWith('/app/todos/'),
          );
          await _settle(tester);
          expect(await back('a todo in a tab of its own'), '/app/todos');
        }
        await tester.tap(find.widgetWithText(FloatingActionButton, 'New todo'));
        await _until(tester, () => find.widgetWithText(TextField, 'Title'));
        await _until(tester, () => tester.view.viewInsets.bottom > 0);
        await _settle(tester);
        final up =
            (tester.view.viewInsets.bottom / tester.view.devicePixelRatio)
                .toStringAsFixed(0);
        final withKeyboard = await back('the keyboard over the sheet');
        final down = await _until(
          tester,
          () => tester.view.viewInsets.bottom == 0,
          orFalse: true,
        );
        keyboard =
            'the keyboard ($up dp) ${down ? 'went down' : 'stayed'} and the '
            'sheet ${withKeyboard == '/app/todos/new' ? 'stayed' : 'went too'}';
        expect(withKeyboard, '/app/todos/new', reason: 'the keyboard first');
        expect(down, isTrue);
        expect(await back('the sheet'), '/app/todos');
        expect(await back('the demo, the sheet gone'), '/');
      }

      final away = lifecycle.since(started);
      say(
        'Back keys (adb shell input keyevent KEYCODE_BACK): '
        '${steps.join('; ')}. With a sheet: $keyboard. The lifecycle '
        'meanwhile: ${away.isEmpty ? 'resumed throughout' : away.join(' → ')}.',
      );
      expect(
        away,
        isNot(contains(AppLifecycleState.hidden.name)),
        reason: 'the app stayed in front',
      );
    },
    skip: !Platform.isAndroid || MacSide.configured == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

/// Frames until [condition] holds — a [Finder] that finds something, or a
/// `bool` — for at most 20 s; a [TestFailure] after that, or `false` when
/// [orFalse].
Future<bool> _until(
  WidgetTester tester,
  Object Function() condition, {
  bool orFalse = false,
}) async {
  bool holds() => switch (condition()) {
    final Finder finder => finder.evaluate().isNotEmpty,
    final bool value => value,
    final other => throw ArgumentError('a Finder or a bool, not $other'),
  };
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!holds()) {
    if (DateTime.now().isAfter(deadline)) {
      if (orFalse) return false;
      throw TestFailure('Not within 20 s: ${condition()}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  }
  return true;
}

/// Frames for a moment: what was opening has opened.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  }
}
