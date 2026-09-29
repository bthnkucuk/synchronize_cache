import 'package:docs_example/features/docs/views/docs_page_view.dart';
import 'package:docs_example/features/logs/views/logs_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

/// The browser's history as the app writes it (QA 2026-09-28 F3 / UI-3):
/// a load — a link, a typed URL, a refresh — is the browser's own entry and
/// the app adds none; a link inside the app adds one; the browser's back
/// from the first page leaves the site.
///
/// The browser is played by a list of entries: the app's
/// `routeInformationUpdated` pushes one (`replace: false`) or replaces the
/// current one, and the back button hands the app the entry before.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  for (final url in [
    '/docs/testing',
    '/app/lab',
    '/docs/cases#c6-merge-a-tally-both-devices-add-to',
    '/logs?levels=warning&since=1h',
  ]) {
    testWidgets('a load of $url adds no entry of the app\'s: the first back '
        'leaves the site', (tester) async {
      final history = History(url)..listen(tester);
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: url);
      await tester.pump(const Duration(seconds: 1));

      expect(history.pushes, 0, reason: 'the load is the browser\'s entry');
      expect(history.entries, [url]);
      expect(app.location.toString(), url);
      expect(await history.back(tester, app), isNull, reason: 'left the site');

      await app.close(tester);
    });
  }

  testWidgets('a refresh adds none either: the entry stays the one of the '
      'page', (tester) async {
    const url = '/docs/testing';
    final history = History(url)..listen(tester);
    var app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: url);
    await app.close(tester);

    // The same tab, the same history, the page loaded again.
    app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: url);
    await tester.pump(const Duration(seconds: 1));
    expect(history.pushes, 0);
    expect(history.entries, [url]);

    await app.close(tester);
  });

  testWidgets('a link adds one entry, and back returns to the page before, '
      'then leaves the site', (tester) async {
    final history = History('/docs/quick-start')..listen(tester);
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/docs/quick-start');

    await TestApp.drive(tester, app.site.openLink(LogsRoute()));
    await app.settle(tester);
    expect(history.entries, ['/docs/quick-start', '/logs']);
    expect(history.pushes, 1);

    expect(await history.back(tester, app), '/docs/quick-start');
    expect(app.location.path, '/docs/quick-start');
    expect(app.coordinator.activePath.activeRoute, isA<DocsPageRoute>());
    expect(await history.back(tester, app), isNull);

    await app.close(tester);
  });

  testWidgets('a cold anchor, then a heading picked in "On this page": the '
      'URL follows the heading in the load\'s own entry, and back leaves '
      'the site — URL and screen never disagree', (tester) async {
    const url = '/docs/cases#c6-merge-a-tally-both-devices-add-to';
    final history = History(url)..listen(tester);
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: url);

    await TestApp.drive(
      tester,
      app.site.openLink(
        DocsPageRoute(
          slug: 'cases',
          anchor: 'c5-lastwritewins-the-later-edit-wins-by-the-clock',
        ),
      ),
    );
    await app.settle(tester);
    expect(history.entries, hasLength(history.at + 1));
    expect(
      Uri.parse(history.current).fragment,
      app.location.fragment,
      reason: 'the address bar is the screen',
    );

    await app.close(tester);
  });
}

/// The history of one browser tab, from the entry the load made.
final class History {
  new(String loaded) : entries = [loaded];

  final List<String> entries;
  var at = 0;
  var pushes = 0;

  String get current => entries[at];

  void listen(WidgetTester tester) => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.navigation, (call) async {
        if (call.method != 'routeInformationUpdated') return null;
        final args = (call.arguments as Map).cast<String, Object?>();
        final uri = '${args['uri'] ?? args['location']}';
        if (args['replace'] == true) {
          entries[at] = uri;
        } else {
          entries
            ..removeRange(at + 1, entries.length)
            ..add(uri);
          at++;
          pushes++;
        }
        return null;
      });

  /// The back button: the entry before, handed to the app as the
  /// browser does — `null` when there is none: the site is left.
  Future<String?> back(WidgetTester tester, TestApp app) async {
    if (at == 0) return null;
    at--;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        MethodCall('pushRouteInformation', {
          'location': current,
          'state': null,
        }),
      ),
      (_) {},
    );
    await app.settle(tester);
    return current;
  }
}
