/// The demo on an iPhone simulator or an Android emulator, driven as a
/// person drives it: the app as `main` starts it (`bootstrap`), the
/// device's own (A), against the backend of the build — signed in as
/// `ios-a` or `android-a` by typing the name, a todo and a note written
/// through their sheets and sent, the Cases page (on Android opened by the
/// app's link from outside, as another app opens it), the Sync lab opened
/// by a link — the app opening its own `docsexample://` URL, which the
/// platform delivers as it delivers any — with `?run=all`, the sync log,
/// and the search.
///
/// Every scenario's outcome is in the output as the lab logs it
/// (`[scenario] K1-2 PASS in 312 ms — …`). Given the Mac's side with
/// `--screenshots <dir>` (`tool/simulator_host.dart`), each step leaves a
/// screenshot there.
///
///     fvm flutter test integration_test/app_tour_test.dart -d <udid> \
///       --dart-define=SIMULATOR_HOST=http://localhost:<port> [--no-uninstall]
///
/// With `--no-uninstall` the app keeps its user signed in: the next start
/// of the app (`fvm flutter run -d <udid>`) opens the demo as them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui';

import 'package:docs_example/bootstrap.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart' show AppWindowBottomBar;
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'support/on_device.dart';

void main() {
  // Every frame the app asks for is drawn, as in the app — not only the
  // test's pumps: what the screenshots show is what a person sees, the
  // keyboard's arrival included.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the demo on the phone: sign in, a todo, a note, the Cases page, the '
      'Sync lab by a link with every scenario, the sync log, the search', (tester) async {
    final shots = _Shots(MacSide.configured);
    final stamp = runStamp();
    final user = '$platformName-a';
    final lines = <String>[];
    // The app's error hooks would keep what fails from the test: the test
    // framework's go back once the app has set its own.
    final onFlutterError = FlutterError.onError;
    final onPlatformError = PlatformDispatcher.instance.onError;
    await bootstrap();
    FlutterError.onError = onFlutterError;
    PlatformDispatcher.instance.onError = onPlatformError;
    final heard = DI.talker.stream.listen((data) {
      final message = data.message ?? '';
      if (message.startsWith('[scenario')) lines.add(message);
    });
    addTearDown(heard.cancel);

    await _until(tester, find.textContaining('Read locally'));
    await shots.take(tester, '10_tour_landing');

    // Who is using this device? A name typed, Sign in — unless the app
    // kept the app's data from the last run (`--no-uninstall`) and
    // signed its last user in again at startup, as a native app does.
    await _eventually(tester, () => DI.session.isReady);
    final restored = DI.session.value.userId;
    await tester.tap(find.text('Try the demo'));
    if (restored == null) {
      await _until(tester, find.text('Who is using this device?'));
      final field = find.widgetWithText(TextField, 'Another name');
      await tester.ensureVisible(field);
      await tester.enterText(field, user);
      await _eventually(
        tester,
        () => tester.view.viewInsets.bottom > 0,
        timeout: const Duration(seconds: 5),
      );
      await _settle(tester);
      await shots.take(tester, '11_tour_sign_in');
      // The keyboard's ✓, as a thumb does: the list's Sign in is below
      // the field, under the keyboard now.
      await tester.testTextInput.receiveAction(TextInputAction.done);
    } else {
      say('Signed in again at startup: $restored.');
      expect(restored, user);
    }
    await _until(tester, find.text('New todo'));
    await _settle(tester);
    await shots.take(tester, '12_tour_todos');
    expect(DI.session.value.userId, user);

    // A todo through its sheet.
    final todoTitle = 'Oat milk from the phone $stamp';
    // The list's own button: an empty list also offers one in its middle.
    await tester.tap(find.widgetWithText(FloatingActionButton, 'New todo'));
    await _until(tester, find.widgetWithText(TextField, 'Title'));
    await tester.enterText(find.widgetWithText(TextField, 'Title'), todoTitle);
    final todoSave = await _saveAboveTheKeyboard(tester, 'the new todo');
    await shots.take(tester, '13_tour_new_todo');
    expect(todoSave, isTrue, reason: 'Save above the keyboard');
    await tester.tap(find.text('Save'));
    await _until(tester, find.text(todoTitle));
    await _settle(tester);
    await shots.take(tester, '14_tour_todo_listed');

    // A note through its sheet.
    await _open(tester, '/app/notes');
    await _until(tester, find.text('New note'));
    await tester.tap(find.widgetWithText(FloatingActionButton, 'New note'));
    await _until(tester, find.widgetWithText(TextField, 'Title'));
    final noteTitle = 'Written on the phone $stamp';
    await tester.enterText(find.widgetWithText(TextField, 'Title'), noteTitle);
    await tester.enterText(
      find.widgetWithText(TextField, 'Body'),
      'The keyboard, the sheet and the save, at a phone’s width.',
    );
    final noteSave = await _saveAboveTheKeyboard(tester, 'the new note');
    await shots.take(tester, '15_tour_new_note');
    expect(noteSave, isTrue, reason: 'Save above the keyboard');
    await tester.tap(find.text('Save'));
    await _until(tester, find.text(noteTitle));
    await _settle(tester);
    await shots.take(tester, '16_tour_note_listed');

    // Both sent, from the sync panel.
    await _open(tester, '/app/sync');
    await _until(tester, find.text('Send now'));
    await _settle(tester);
    await shots.take(tester, '17_tour_sync_panel');
    await tester.tap(find.text('Send now'));
    final session = DI.session.value.session!;
    final sent = await _eventually(
      tester,
      () async =>
          await session.db.outbox
              .watchPendingCount(kinds: session.sync.kinds)
              .first ==
          0,
    );
    final other = await OtherDevice.of(user);
    final todo = session.todos;
    final mine = (await todo.getAll()).firstWhere((t) => t.title == todoTitle);
    final onServer = await http.get(
      backend.resolve('/todos/${mine.id}'),
      headers: other.headers,
    );
    say(
      'Tour: signed in as ${DI.session.value.userId}; the todo and the '
      'note ${sent ? 'sent' : 'NOT sent'}; the server has the todo: '
      '${onServer.statusCode} '
      '"${onServer.statusCode == 200 ? (jsonDecode(onServer.body) as Map)['title'] : ''}".',
    );
    expect(sent, isTrue);
    expect(onServer.statusCode, 200);
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);

    // The Cases page — on Android by the app's link from outside, as a
    // browser or a mail opens it (`am start` with the link: the activity's
    // new intent, the engine's pushRouteInformation).
    final cases = Uri.parse('docsexample:///app/lab/cases');
    final mac = MacSide.configured;
    if (Platform.isAndroid && mac != null) {
      final opened = await mac.link(cases);
      say('The link $cases from outside: ${opened.detail}.');
    } else {
      await _open(tester, cases.path);
    }
    await _until(tester, find.text('Cases'));
    await _settle(tester);
    await shots.take(tester, '18_tour_cases');

    // The Sync lab, by a link the app opens itself: the platform hands the
    // app its own URL as it would any — iOS's scene's openURLContexts,
    // Android's activity's new intent — the engine's pushRouteInformation,
    // the router.
    final link = Uri.parse('docsexample:///app/lab/sync?run=all');
    final opened = await launchUrl(link);
    await _until(
      tester,
      find.text('Sync scenarios'),
      timeout: const Duration(seconds: 15),
    );
    say(
      'The link $link: launchUrl ${opened ? 'opened it' : 'did NOT open it'}; '
      'the page is ${DI.coordinator.currentUri}.',
    );
    await _settle(tester);
    await shots.take(tester, '19_tour_sync_lab_running');
    final summary = await _eventually(
      tester,
      () => lines.any((line) => line.startsWith('[scenarios] ')),
      timeout: const Duration(minutes: 20),
    );
    for (final line in lines) {
      say(line);
    }
    await _settle(tester);
    await shots.take(tester, '20_tour_sync_lab_done');
    expect(opened, isTrue);
    expect(summary, isTrue, reason: 'every scenario ran');
    final failed = [
      for (final line in lines)
        if (line.startsWith('[scenario] ') && line.contains(' FAIL in ')) line,
    ];

    // The sync log.
    // Newest first: the catch-ups L4 and L5 set off for this user too (the
    // binding and the network are the whole app's) are on top.
    await _open(tester, '/app/sync-log');
    await _until(tester, find.textContaining(' received'));
    await _settle(tester);
    await shots.take(tester, '21_tour_sync_log');

    // The search.
    await _open(tester, '/app/search');
    final search = find.widgetWithText(
      TextField,
      'Search everything on this device',
    );
    await _until(tester, search);
    // This run's todo: every run of the tour left one called so. The hit
    // is a Text; the field, which holds the same words, is not.
    final hit = find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          (widget.data ?? widget.textSpan?.toPlainText() ?? '').contains(
            'Oat milk from the phone $stamp',
          ),
    );
    await tester.enterText(search, 'oat milk $stamp');
    // The results follow the field after its debounce: a moment.
    await _settle(tester);
    await _settle(tester);
    await shots.take(tester, '22_tour_search_typing');
    final ratio = tester.view.devicePixelRatio;
    final keyboardTop =
        (tester.view.physicalSize.height - tester.view.viewInsets.bottom) /
        ratio;
    // Built only where the list shows it: in sight, or nowhere.
    final typing = hit.evaluate().isEmpty ? null : tester.getRect(hit.first);
    final bars = find.byType(AppWindowBottomBar).evaluate().length;
    // The keyboard's search key, as a thumb does: the keyboard goes down.
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _eventually(
      tester,
      () => tester.view.viewInsets.bottom == 0,
      timeout: const Duration(seconds: 5),
    );
    await _until(tester, hit);
    await _settle(tester);
    await shots.take(tester, '23_tour_search_results');
    final screen = tester.view.physicalSize.height / ratio;
    final bar = tester.getRect(find.byType(AppWindowBottomBar));
    final submitted = tester.getRect(hit.first);
    // Where a thumb finds it: the results scroll under the controls.
    await tester.ensureVisible(hit.first);
    await _settle(tester);
    await shots.take(tester, '24_tour_search_scrolled');
    final scrolled = tester.getRect(hit.first);
    say(
      'Search while typing: the keyboard up to '
      '${keyboardTop.toStringAsFixed(0)} pt, the hit '
      '${typing == null ? 'not in sight (not even built: below the kind chips and the sort, under the keyboard)' : 'at ${typing.top.toStringAsFixed(0)}–${typing.bottom.toStringAsFixed(0)} pt (${typing.bottom <= keyboardTop ? 'in sight' : 'under the keyboard'})'}; '
      "the window's bottom bar ${bars == 0 ? 'stepped aside' : 'drawn'}. "
      'After the search key: the keyboard down, the hit at '
      '${submitted.top.toStringAsFixed(0)}–${submitted.bottom.toStringAsFixed(0)} pt '
      'of ${screen.toStringAsFixed(0)}, the bottom bar from '
      '${bar.top.toStringAsFixed(0)} pt '
      '(${submitted.bottom <= bar.top ? 'in sight' : 'below the fold'}); scrolled to, '
      '${scrolled.top.toStringAsFixed(0)}–${scrolled.bottom.toStringAsFixed(0)} pt.',
    );
    expect(bars, 0, reason: 'the keyboard covers the bottom bar');
    expect(
      scrolled.bottom,
      lessThanOrEqualTo(bar.top),
      reason: 'the hit within reach once the keyboard is down',
    );

    expect(failed, isEmpty, reason: failed.join('\n'));
  }, timeout: const Timeout(Duration(minutes: 30)));
}

/// The screenshots of the tour, taken by the Mac when the screen shows the
/// step — none without the Mac's side.
final class _Shots {
  new(this._mac);

  final MacSide? _mac;

  Future<void> take(WidgetTester tester, String name) async {
    final mac = _mac;
    if (mac == null) return;
    await tester.pump();
    final response = await http.post(
      mac.url.resolve('/screenshots'),
      body: jsonEncode({'name': name}),
    );
    say('Screenshot $name: ${response.statusCode} ${response.body}');
  }
}

/// Whether the sheet's Save is where a finger can reach it once the
/// keyboard is up: above the keyboard, after the sheet's content scrolled
/// to it if it had to. A test's tap reaches a widget under the keyboard —
/// the keyboard is the system's, not the app's — so this is measured.
Future<bool> _saveAboveTheKeyboard(WidgetTester tester, String what) async {
  final up = await _eventually(
    tester,
    () => tester.view.viewInsets.bottom > 0,
    timeout: const Duration(seconds: 5),
  );
  // The keyboard's animation, and the sheet's answer to it.
  await _settle(tester);
  final ratio = tester.view.devicePixelRatio;
  final keyboardTop =
      (tester.view.physicalSize.height - tester.view.viewInsets.bottom) / ratio;
  final save = find.text('Save');
  final before = tester.getRect(save);
  await tester.ensureVisible(save);
  await _settle(tester);
  final after = tester.getRect(save);
  final reachable = up && after.bottom <= keyboardTop + 0.5;
  say(
    'Keyboard over $what: ${up ? 'up, its top at ${keyboardTop.toStringAsFixed(0)} pt' : 'NOT up'}; '
    'Save at ${before.top.toStringAsFixed(0)}–${before.bottom.toStringAsFixed(0)} pt, '
    'after scrolling to it ${after.top.toStringAsFixed(0)}–${after.bottom.toStringAsFixed(0)} pt: '
    '${reachable ? 'above the keyboard' : 'UNDER the keyboard'}.',
  );
  return reachable;
}

/// Opens [path] as a link from outside opens it: the engine's
/// `pushRouteInformation` with the app's own URL.
Future<void> _open(WidgetTester tester, String path) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': 'docsexample://$path'}),
    ),
    (_) {},
  );
  await tester.pump();
}

/// Frames until [finder] finds something, for at most [timeout].
Future<void> _until(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      throw TestFailure('Not on screen within $timeout: $finder');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  }
}

/// Frames for a moment: what was opening has opened.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  }
}

/// Frames until [condition] holds, for at most [timeout].
Future<bool> _eventually(
  WidgetTester tester,
  FutureOr<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump();
  }
  return true;
}
