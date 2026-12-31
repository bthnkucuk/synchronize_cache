import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/cases/views/cases_lab_view.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/lab/data/scenarios/table_scenarios.dart';
import 'package:docs_example/features/tables/data/feature_repository.dart';
import 'package:docs_example/features/tables/model/table_catalogue.dart';
import 'package:docs_example/features/tables/views/tables_purge_dialog_view.dart';
import 'package:docs_example/features/tables/views/tables_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zenrouter/zenrouter.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The Tables page, `/app/tables`: every synced table of the demo, row by
/// row — the rows on this device with their chips, a peek at the server,
/// the buttons that change a row here or elsewhere, and after a sync the
/// sync log's story of each row it did something to.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  Future<TestApp> open(WidgetTester tester, {String query = ''}) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/tables$query');
    // Tall, so the lazy list builds every table.
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    return app;
  }

  test('it is a pinned section of the window under "Look inside", for '
      'somebody signed in', () {
    final tab = TablesTab(queries: const {'table': 'labels'});
    // A pinned section of "Look inside", like the sync log: no × of its own.
    expect(tab, isA<DemoTab>());
    expect(tab, isNot(isA<DemoItemTab>()));
    expect(tab.section, DemoSection.tables);
    expect(tab.section.group, DemoSectionGroup.inside);
    expect(tab.layout, DemoTabsLayout);
    expect(tab.deeplinkStrategy, DeeplinkStrategy.custom);
    expect(tab, isA<RequiresSignIn>());
    // One tab, whatever table it is opened at.
    expect(tab.tabId, '/app/tables');
    expect(tab.toUri().toString(), '/app/tables?table=labels');
  });

  testWidgets('the sync log, the Lab and a case card open it — the case card '
      'at its table', (tester) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/sync-log');

    await press(tester, app, find.widgetWithText(OutlinedButton, 'Tables'));
    expect(app.location.path, '/app/tables');

    await TestApp.drive(
      tester,
      DemoTabs.open(DemoTabs.pinnedOf(DemoSection.lab)),
    );
    await app.settle(tester);
    await press(
      tester,
      app,
      find.text('Tables — every synced table, row by row'),
    );
    expect(app.location.path, '/app/tables');

    tester.view.physicalSize = const Size(1440, 20000);
    await TestApp.drive(tester, DemoTabs.open(CasesLabRoute()));
    await app.settle(tester);
    await press(tester, app, find.byKey(const ValueKey('see C4')));
    expect(app.location.toString(), '/app/tables?table=preferences');

    await app.close(tester);
  });

  testWidgets('?run= runs the table scenarios it names as the page opens, '
      'writes each outcome to the log, and leaves the URL', (tester) async {
    final lines = <String>[];
    final listening = DI.talker.stream.listen(
      (line) => lines.add(line.message ?? ''),
    );
    addTearDown(listening.cancel);
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/tables?run=R2');
    tester.view.physicalSize = const Size(1440, 20000);
    await app.settle(tester);
    AppResultRow row(String id) => tester.widget<AppResultRow>(
      find.byKey(ValueKey('scenario $id'), skipOffstage: false),
    );

    for (var i = 0; i < 300 && row('R2').state != AppResultState.pass; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (i % 5 == 4) await TestApp.realTurn(tester);
    }

    expect(row('R2').state, AppResultState.pass);
    expect(row('R1').state, AppResultState.notRun);
    expect(app.location.queryParameters, isNot(contains('run')));
    expect(
      lines,
      contains(
        allOf(
          startsWith('[scenario] R2 PASS in '),
          contains('keys it on "id"'),
        ),
      ),
    );

    await app.close(tester);
  });

  testWidgets('every table of the catalogue has its section, in its group', (
    tester,
  ) async {
    final app = await open(tester);

    expect(find.byType(TablesView), findsOneWidget);
    for (final table in shownTables) {
      expect(
        find.byKey(ValueKey('section ${table.kind}')),
        findsOneWidget,
        reason: table.kind,
      );
    }
    for (final group in TableGroup.values) {
      expect(find.text(group.title), findsWidgets, reason: group.title);
    }
    expect(find.byType(AppTableSection), findsNWidgets(shownTables.length));
    // The scenarios' line names every scenario the page runs, family by
    // family: R1–R5, W9, T1–T3 (it said R1–R3 and T1–T3).
    final ids = <String, List<String>>{};
    for (final scenario in tableScenarios) {
      ids.putIfAbsent(scenario.id[0], () => []).add(scenario.id);
    }
    for (final family in ids.values) {
      final range = family.length == 1
          ? family.single
          : '${family.first}–${family.last}';
      expect(find.textContaining('($range)'), findsOneWidget, reason: range);
    }
    expect(tester.takeException(), isNull);

    await app.close(tester);
  });

  testWidgets('serverWins, row by row: set up, rename here — the row waits '
      'to be sent — rename elsewhere, Send now: the row says the server\'s '
      'name was kept and yours dropped, and opens the run', (tester) async {
    final app = await open(tester);
    const work = 'tag-alice-work';

    await press(tester, app, find.text('Set up the conflict tables'));
    expect(inRow('tags', work, find.text('work')), findsOneWidget);
    expect(inRow('tags', work, find.text('Synced')), findsOneWidget);
    expect(inRow('tags', work, find.text('THIS DEVICE')), findsOneWidget);

    await press(tester, app, inRow('tags', work, find.text('Rename here')));
    expect(inRow('tags', work, find.text('office')), findsOneWidget);
    expect(
      inRow('tags', work, find.text('Changes not sent yet')),
      findsOneWidget,
    );

    await press(
      tester,
      app,
      inRow('tags', work, find.text('Rename elsewhere')),
    );
    await press(tester, app, find.byTooltip('Send now'));

    // serverWins: the server's name stays, stamped with the other device.
    expect(inRow('tags', work, find.text('team')), findsOneWidget);
    expect(inRow('tags', work, find.text('LAB')), findsOneWidget);
    expect(inRow('tags', work, find.text('Synced')), findsOneWidget);
    expect(
      inRow(
        'tags',
        work,
        find.textContaining(
          "name: the server's “team” kept; yours “office” "
          'dropped',
        ),
      ),
      findsOneWidget,
    );

    await press(tester, app, inRow('tags', work, find.text('See the run')));
    expect(app.location.path, startsWith('/app/sync-log/'));
    expect(
      find.text("Conflict — the Lab's other device's version kept"),
      findsWidgets,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('"Ask the server" reads what the server holds, and says whether '
      'it is what this device has', (tester) async {
    final app = await open(tester);
    const home = 'tag-alice-home';
    await press(tester, app, find.text('Set up the conflict tables'));

    await press(tester, app, inRow('tags', home, find.text('Ask the server')));
    expect(
      inRow('tags', home, find.textContaining('The same as here.')),
      findsOneWidget,
    );

    await press(tester, app, inRow('tags', home, find.text('Rename here')));
    await press(tester, app, inRow('tags', home, find.text('Ask the server')));
    expect(
      inRow(
        'tags',
        home,
        find.textContaining('Not what this device has: name'),
      ),
      findsOneWidget,
    );
    // Asking wrote nothing: the rename still waits.
    expect(
      inRow('tags', home, find.text('Changes not sent yet')),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('merge and clientWins say what they did, field by field', (
    tester,
  ) async {
    final app = await open(tester);
    await press(tester, app, find.text('Set up the conflict tables'));
    const tally = 'tally-alice';
    const prefs = 'prefs-alice-a';

    await press(tester, app, inRow('counters', tally, find.text('+1 here')));
    await press(
      tester,
      app,
      inRow('counters', tally, find.text('+2 elsewhere')),
    );
    await press(
      tester,
      app,
      inRow('preferences', prefs, find.text('Toggle compact here')),
    );
    await press(
      tester,
      app,
      inRow('preferences', prefs, find.text('Change theme elsewhere')),
    );
    await press(tester, app, find.byTooltip('Send now'));

    expect(
      inRow('counters', tally, find.textContaining('counts: merged into')),
      findsOneWidget,
    );
    expect(
      inRow('counters', tally, find.textContaining('A 1 · LAB 2')),
      findsWidgets,
    );
    expect(
      inRow('preferences', prefs, find.textContaining('compact: yours')),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('checklists: the items reference their checklist; a pulled '
      'update of the checklist keeps them; a delete elsewhere comes back as '
      'tombstones, and a restore brings them back', (tester) async {
    final app = await open(tester, query: '?table=checklists');
    final session = app.session.value.session!;

    await press(tester, app, find.text('Add a checklist'));
    final list = (await TestApp.drive(
      tester,
      session.db.select(session.db.checklists).getSingle(),
    ));
    expect(
      inSection('checklists', find.textContaining('Passport')),
      findsOneWidget,
    );
    await press(tester, app, inSection('checklists', find.text('Send now')));
    expect(backendItems(app), hasLength(3));

    await press(
      tester,
      app,
      inRow('checklists', list.id, find.text('Rename elsewhere')),
    );
    await press(tester, app, inSection('checklists', find.text('Get changes')));
    expect(
      inRow('checklists', list.id, find.text('Weekend away')),
      findsOneWidget,
    );
    final items = await TestApp.drive(
      tester,
      session.db.select(session.db.checklistItems).get(),
    );
    expect(items, hasLength(3), reason: 'the upsert kept the children');

    await press(
      tester,
      app,
      inRow('checklists', list.id, find.text('Delete elsewhere')),
    );
    await press(tester, app, inSection('checklists', find.text('Get changes')));
    expect(
      inRow('checklists', list.id, find.text('TOMBSTONE')),
      findsOneWidget,
    );
    final gone = await TestApp.drive(
      tester,
      session.db.select(session.db.checklistItems).get(),
    );
    expect(gone.where((item) => item.deletedAt != null), hasLength(3));

    await press(
      tester,
      app,
      inRow('checklists', list.id, find.text('Restore')),
    );
    await press(tester, app, inSection('checklists', find.text('Send now')));
    expect(inRow('checklists', list.id, find.text('TOMBSTONE')), findsNothing);
    expect(
      app.backend.records.entries
          .where((e) => e.key.startsWith('checklist_items/'))
          .where((e) => e.value['deleted_at'] == null),
      hasLength(3),
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('checklists: a delete whose tombstone the server purged never '
      'arrives — the row stays; a full resync that clears the tables takes '
      'it away', (tester) async {
    final app = await open(tester, query: '?table=checklists');
    final session = app.session.value.session!;

    await press(tester, app, find.text('Add a checklist'));
    final list = await TestApp.drive(
      tester,
      session.db.select(session.db.checklists).getSingle(),
    );
    await press(tester, app, inSection('checklists', find.text('Send now')));
    await press(
      tester,
      app,
      inRow('checklists', list.id, find.text('Delete elsewhere')),
    );
    await press(
      tester,
      app,
      inSection('checklists', find.text('The server forgets its tombstones')),
    );
    expect(
      app.backend.records.keys.where((key) => key.startsWith('checklist')),
      isEmpty,
      reason: 'the server forgot the checklist and its items',
    );

    await press(tester, app, inSection('checklists', find.text('Get changes')));
    expect(inRow('checklists', list.id, find.text('TOMBSTONE')), findsNothing);
    final items = await TestApp.drive(
      tester,
      session.db.select(session.db.checklistItems).get(),
    );
    expect(items, hasLength(3));
    expect(items.where((item) => item.deletedAt != null), isEmpty);
    expect(
      inSection('checklists', find.textContaining('Passport')),
      findsOneWidget,
    );

    await press(
      tester,
      app,
      inSection(
        'checklists',
        find.text('Full resync, every table cleared first'),
      ),
    );
    expect(
      await TestApp.drive(
        tester,
        session.db.select(session.db.checklists).get(),
      ),
      isEmpty,
    );
    expect(
      await TestApp.drive(
        tester,
        session.db.select(session.db.checklistItems).get(),
      ),
      isEmpty,
    );
    expect(
      inSection('checklists', find.textContaining('Passport')),
      findsNothing,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('readings: twenty wait to be sent, one request carries them, '
      'and the two the server refuses say so on their own rows', (
    tester,
  ) async {
    final app = await open(tester, query: '?table=readings');
    final session = app.session.value.session!;

    await press(tester, app, find.text('Add 20, two out of range'));
    expect(
      inSection('readings', find.text('Waiting to be sent')),
      findsNWidgets(12),
    );

    await sendReadings(tester, app);

    expect(
      inSection(
        'readings',
        find.textContaining('1 request carrying 20 operations'),
      ),
      findsOneWidget,
    );
    final refused = [
      for (final reading in await TestApp.drive(
        tester,
        session.db.select(session.db.readings).get(),
      ))
        if (reading.value > 100) reading.id,
    ];
    expect(refused, hasLength(2));
    for (final id in refused) {
      expect(
        inRow('readings', id, find.text('Refused 1 of 5')),
        findsOneWidget,
      );
    }
    expect(
      inSection('readings', find.text('Refused 1 of 5')),
      findsNWidgets(2),
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('readings: a 429 with Retry-After — the batch\'s rows say when '
      'they are sent again, and are', (tester) async {
    final app = await open(tester, query: '?table=readings');

    await press(tester, app, find.text('Add 20 readings'));
    await press(tester, app, find.text('Answer the next send 429'));
    await tester.tap(find.text('Send the readings'));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      if (find.textContaining('Retrying at').evaluate().isNotEmpty) break;
    }
    expect(
      inSection('readings', find.textContaining('Retrying at')),
      findsNWidgets(12),
    );

    await sendReadings(tester, app);
    expect(inSection('readings', find.text('Synced')), findsNWidgets(12));
    expect(
      inSection('readings', find.textContaining('1 answered 429, waited')),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('labels: a new colour queues "colour" alone; a note changed '
      'elsewhere is merged with it, field by field', (tester) async {
    final app = await open(tester, query: '?table=labels');
    final session = app.session.value.session!;

    await press(tester, app, find.text('Add a label'));
    await press(tester, app, inSection('labels', find.text('Send now')));
    final label = await TestApp.drive(
      tester,
      session.db.select(session.db.labels).getSingle(),
    );

    await press(
      tester,
      app,
      inRow('labels', label.id, find.text('New colour here')),
    );
    final queued = await TestApp.drive(
      tester,
      session.db.outbox.getEntries(kinds: const {'labels'}),
    );
    expect(queued.single.changedFields, {'colour'});

    await press(
      tester,
      app,
      inRow('labels', label.id, find.text('Note elsewhere')),
    );
    await press(tester, app, inSection('labels', find.text('Send now')));

    final merged = app.backend.records['labels/${label.id}']!;
    expect(merged['colour'], isNot(label.colour));
    expect('${merged['note']}', startsWith("Noted on the Lab's device"));
    expect(
      inRow('labels', label.id, find.textContaining('colour: yours')),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('giving up on old label edits: a dialog route names each edit '
      'that goes; the label keeps it, the server never gets it', (
    tester,
  ) async {
    final app = await open(tester, query: '?table=labels');
    final session = app.session.value.session!;
    await press(tester, app, find.text('Add a label'));
    await press(tester, app, inSection('labels', find.text('Send now')));
    final label = await TestApp.drive(
      tester,
      session.db.select(session.db.labels).getSingle(),
    );
    // An edit queued two minutes ago, by this device's clock then.
    await TestApp.drive(
      tester,
      FeatureRepository(
        session.db,
        userId: 'alice',
        deviceId: 'A',
        clock: () => DateTime.now().subtract(const Duration(minutes: 2)),
      ).editLabel(label, colour: 'lime'),
    );
    await app.settle(tester);

    await press(
      tester,
      app,
      find.text('Give up on edits older than a minute…'),
    );
    expect(app.location.path, '/app/tables/purge');
    expect(find.byType(TablesPurgeDialogView), findsOneWidget);
    expect(
      find.textContaining('“${label.name}” — colour · queued'),
      findsOneWidget,
    );

    await press(tester, app, find.text('Give them up'));
    expect(find.byType(TablesPurgeDialogView), findsNothing);
    expect(app.location.path, '/app/tables');
    expect(
      await TestApp.drive(
        tester,
        session.db.outbox.getEntries(kinds: const {'labels'}),
      ),
      isEmpty,
    );
    expect(inRow('labels', label.id, find.text('colour lime')), findsOneWidget);
    expect(app.backend.records['labels/${label.id}']!['colour'], label.colour);
    expect(find.text('One label edit given up'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3's N6: a row's note was the last run that touched it, also a
  // run that only read it again ("Already as the server has it").
  testWidgets('N6: a row\'s note is the last run that changed it — a later '
      'run that read it again as it was does not take its place', (
    tester,
  ) async {
    final app = await open(tester);
    final session = app.session.value.session!;
    const work = 'tag-alice-work';
    await press(tester, app, find.text('Set up the conflict tables'));
    await press(tester, app, inRow('tags', work, find.text('Rename here')));
    await press(
      tester,
      app,
      inRow('tags', work, find.text('Rename elsewhere')),
    );
    await press(tester, app, find.byTooltip('Send now'));
    final kept = inRow(
      'tags',
      work,
      find.textContaining("name: the server's “team” kept"),
    );
    expect(kept, findsOneWidget);

    // Every row read again, as it is: nothing changed.
    await TestApp.drive(tester, session.sync.service.fullResync());
    await app.settleSync(tester);

    expect(kept, findsOneWidget, reason: 'the conflict is still its story');
    expect(
      inRow('tags', work, find.textContaining('Already as the server has it')),
      findsNothing,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3's N7: after a conflict the row read "team", and the peek
  // above its note still said what the server had held before ("home").
  testWidgets('N7: a peek at the server goes when its row changes', (
    tester,
  ) async {
    final app = await open(tester);
    const home = 'tag-alice-home';
    await press(tester, app, find.text('Set up the conflict tables'));
    await press(tester, app, inRow('tags', home, find.text('Rename here')));
    await press(tester, app, inRow('tags', home, find.text('Ask the server')));
    final peek = inRow('tags', home, find.textContaining('“home”'));
    expect(peek, findsOneWidget);

    await press(
      tester,
      app,
      inRow('tags', home, find.text('Rename elsewhere')),
    );
    await press(tester, app, find.byTooltip('Send now'));

    // serverWins: the row is now the other device's name.
    expect(inRow('tags', home, find.text('team')), findsOneWidget);
    expect(peek, findsNothing, reason: 'the server no longer holds "home"');

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3's N9: after W9 gave an edit up the chip said "Synced — the
  // same version" while the peek said the server differs.
  testWidgets('N9: a label edit given up says so on its row — not "Synced" — '
      'until the server\'s next version arrives', (tester) async {
    final app = await open(tester, query: '?table=labels');
    final session = app.session.value.session!;
    await press(tester, app, find.text('Add a label'));
    await press(tester, app, inSection('labels', find.text('Send now')));
    // Read once: the next pull brings only what is newer.
    await press(tester, app, find.byTooltip('Get changes'));
    final label = await TestApp.drive(
      tester,
      session.db.select(session.db.labels).getSingle(),
    );
    await TestApp.drive(
      tester,
      FeatureRepository(
        session.db,
        userId: 'alice',
        deviceId: 'A',
        clock: () => DateTime.now().subtract(const Duration(minutes: 2)),
      ).editLabel(label, colour: 'lime'),
    );
    await app.settle(tester);
    await press(
      tester,
      app,
      find.text('Give up on edits older than a minute…'),
    );
    await press(tester, app, find.text('Give them up'));

    expect(inRow('labels', label.id, find.text('Synced')), findsNothing);
    expect(
      inRow('labels', label.id, find.text('Given up here')),
      findsOneWidget,
    );
    await press(
      tester,
      app,
      inRow('labels', label.id, find.text('Ask the server')),
    );
    expect(
      inRow('labels', label.id, find.textContaining('Not what this device')),
      findsOneWidget,
    );
    // A pull that brings nothing newer changes nothing.
    await press(tester, app, find.byTooltip('Get changes'));
    expect(
      inRow('labels', label.id, find.text('Given up here')),
      findsOneWidget,
    );

    // The server's next version: the row is the server's again.
    await press(
      tester,
      app,
      inRow('labels', label.id, find.text('Note elsewhere')),
    );
    await press(tester, app, find.byTooltip('Get changes'));
    expect(inRow('labels', label.id, find.text('Given up here')), findsNothing);
    expect(inRow('labels', label.id, find.text('Synced')), findsOneWidget);
    expect(
      inRow('labels', label.id, find.text('colour ${label.colour}')),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3's N10 (proposal TB-1): an item pulled on its own — a tick
  // from another device — stayed drawn as it was until a reload.
  testWidgets('N10: a checklist item pulled on its own is drawn as it '
      'arrived', (tester) async {
    final app = await open(tester, query: '?table=checklists');
    final session = app.session.value.session!;
    await press(tester, app, find.text('Add a checklist'));
    await press(tester, app, inSection('checklists', find.text('Send now')));
    final item = (await TestApp.drive(
      tester,
      session.db.select(session.db.checklistItems).get(),
    )).firstWhere((item) => item.title == 'Passport');
    expect(
      inRow('checklist_items', item.id, find.text('Tick here')),
      findsOneWidget,
    );

    await press(
      tester,
      app,
      inRow('checklist_items', item.id, find.text('Tick elsewhere')),
    );
    await press(tester, app, inSection('checklists', find.text('Get changes')));

    expect(
      inRow('checklist_items', item.id, find.text('Untick here')),
      findsOneWidget,
      reason: 'drawn ticked, as it arrived',
    );
    expect(inRow('checklist_items', item.id, find.text('LAB')), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3's N8: "an edit sends only the fields it changed" — the
  // request carries the whole row.
  testWidgets('N8: the labels and the edit sheet say what an edit sends: '
      'the whole row, with the fields it changed', (tester) async {
    final app = await open(tester, query: '?table=labels');
    expect(
      inSection('labels', find.textContaining('sends only the fields')),
      findsNothing,
    );
    expect(
      inSection('labels', find.textContaining('carries the whole row')),
      findsOneWidget,
    );
    expect(
      [
        for (final table in shownTables) table.sentence,
        for (final group in TableGroup.values) group.subtitle,
      ].where((text) => text.contains('sends only')),
      isEmpty,
    );

    // The todo's edit sheet said "Only the fields you change are sent."
    final todo = await TestApp.drive(
      tester,
      app.session.value.session!.todos.create(title: 'Whole'),
    );
    await TestApp.drive(
      tester,
      app.coordinator.routerDelegate.setNewRoutePath(
        Uri.parse('/app/todos/${todo.id}/edit'),
      ),
    );
    await app.settle(tester);
    expect(find.text('Edit todo'), findsOneWidget);
    expect(find.textContaining('Only the fields'), findsNothing);
    expect(find.textContaining('sent whole'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 3's N11: "Sending the readings did not work — HTTP error 400"
  // for a send that delivered 18 of 20.
  testWidgets('N11: a send of the readings that the server partly refused '
      'says how many went and how many were refused — not "did not work"', (
    tester,
  ) async {
    final app = await open(tester, query: '?table=readings');
    await press(tester, app, find.text('Add 20, two out of range'));

    await sendReadings(tester, app);

    expect(find.textContaining('did not work'), findsNothing);
    expect(find.text('18 of 20 readings sent — 2 refused'), findsOneWidget);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  // QA round 4's N32: after a send of the readings that the server partly
  // refused, the pill read "Online, 2 waiting" and the sync panel "2 changes
  // waiting to be sent" — the two refused readings, which only "Send the
  // readings" sends: the panel's Send now sent nothing, and the count never
  // went down.
  testWidgets('N32: the refused readings are not counted as waiting by the '
      'pill and the panel, whose Send now cannot send them; the readings say '
      'they were refused', (tester) async {
    final app = await open(tester, query: '?table=readings');
    await press(tester, app, find.text('Add 20, two out of range'));
    await sendReadings(tester, app);
    expect(find.text('18 of 20 readings sent — 2 refused'), findsOneWidget);
    await app.settleSync(tester);

    final pill = tester.widget<AppStatusPill>(find.byType(AppStatusPill));
    expect(pill.pending, 0, reason: 'nothing the pill\'s sync can send');
    final service = app.session.value.session!.sync.service;
    expect(service.value.pending, 0, reason: 'the panel\'s count');
    expect(service.value.stuck, 0);

    // Where they are: the readings, refused.
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is AppTableNote &&
            widget.label == '2 refused — fix and retry',
      ),
      findsOneWidget,
    );

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });

  testWidgets('opened with ?table=, the page shows that table first', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/tables?table=labels');
    await app.settle(tester);

    final section = find.byKey(const ValueKey('section labels'));
    expect(section, findsOneWidget);
    final top = tester.getTopLeft(section).dy;
    final view = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(top, lessThan(view));
    expect(app.location.toString(), '/app/tables?table=labels');

    await app.close(tester);
  });

  testWidgets('at 320 wide with text at 1.5× nothing overflows', (
    tester,
  ) async {
    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/tables', screen: TestScreen.narrow);
    tester.view.physicalSize = const Size(320, 30000);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await app.settle(tester);
    await press(tester, app, find.text('Set up the conflict tables'));
    await press(tester, app, find.text('Add a checklist'));
    await press(tester, app, find.text('Add 20 readings'));

    expect(tester.takeException(), isNull);

    await TestApp.letToastsGo(tester);
    await app.close(tester);
  });
}

// ---------------------------------------------------------------------------
// The rest of the tests share these.
// ---------------------------------------------------------------------------

Finder inRow(String kind, String id, Finder finder) => find.descendant(
  of: find.byKey(ValueKey('row $kind/$id')),
  matching: finder,
);

Finder inSection(String kind, Finder finder) => find.descendant(
  of: find.byKey(ValueKey('section $kind')),
  matching: finder,
);

Future<void> press(WidgetTester tester, TestApp app, Finder button) async {
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await app.settleSync(tester);
}

/// Sends the readings, and waits until the page is done with it: an
/// engine of their own, which the sync's settling does not know.
Future<void> sendReadings(WidgetTester tester, TestApp app) async {
  final send = find.text('Send the readings');
  if (find.textContaining('Retrying at').evaluate().isEmpty) {
    await tester.ensureVisible(send);
    await tester.tap(send);
  }
  for (var i = 0; i < 100; i++) {
    await TestApp.realTurn(tester);
    await tester.pump(const Duration(milliseconds: 100));
    final done = tester
        .widgetList<AppTableNote>(find.byType(AppTableNote))
        .any((note) => note.label == 'The last send');
    if (done) break;
  }
  await app.settle(tester);
}

/// The checklist items the backend holds.
List<Map<String, Object?>> backendItems(TestApp app) => [
  for (final MapEntry(:key, :value) in app.backend.records.entries)
    if (key.startsWith('checklist_items/')) value,
];
