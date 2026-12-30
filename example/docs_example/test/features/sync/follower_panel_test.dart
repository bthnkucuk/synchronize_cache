import 'package:docs_example/features/sync/cubit/live_updates.dart';
import 'package:docs_example/features/sync/model/last_sync.dart';
import 'package:docs_example/features/sync/model/lead_news.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/fake_leadership.dart';
import '../../helpers/test_app.dart';

/// QA round 3's N20, N21: the sync panel of a tab that follows (SD-1) said
/// "No sync yet on this device" while the lead tab had run hundreds of
/// runs, and "Live updates: off" with the switch off while the user's
/// setting was on and the lead tab's feed connected. It shows the lead
/// tab's, as that tab tells it.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets("a tab that follows shows the lead tab's last run and its live "
      "feed — in the other tab — and its switch says the setting", (
    tester,
  ) async {
    final tabs = FakeLeadershipGroup();
    final leadTab = tabs.member();
    final news = LeadNews(
      lastSync: LastSyncSummary(
        what: 'Send now',
        at: DateTime.now().toUtc(),
        stats: const SyncStats(pushed: 2),
        stuckOps: 0,
      ),
      live: const LiveUpdatesStatus(
        enabled: true,
        state: LiveUpdatesState.connected,
      ),
    );
    // The lead tab answers "news" with its news, as a SyncService does.
    final answering = leadTab.asked.listen((what) {
      if (what == 'news') leadTab.tell(news.encode());
    });
    addTearDown(answering.cancel);
    final app = TestApp(
      bundle: bundle,
      signedIn: 'alice',
      leadership: (_) => tabs.member(),
    );
    await app.pump(tester, location: '/app/sync');
    await app.settle(tester);

    expect(
      find.textContaining('Another tab of this device runs the sync'),
      findsOneWidget,
    );
    expect(find.text('No sync yet on this device'), findsNothing);
    expect(
      find.textContaining('Last, in the other tab: Send now — 2 sent'),
      findsOneWidget,
    );
    expect(
      find.text('Live updates: on — connected — in the other tab'),
      findsOneWidget,
    );
    final liveSwitch = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Live updates'),
    );
    expect(liveSwitch.value, isTrue);

    // The lead tab's feed drops: the panel follows what it tells.
    leadTab.tell(
      const LeadNews(
        live: LiveUpdatesStatus(
          enabled: true,
          state: LiveUpdatesState.reconnecting,
        ),
      ).encode(),
    );
    await app.settle(tester);
    expect(
      find.text('Live updates: on — reconnecting… — in the other tab'),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
    await leadTab.close();
  });
}
