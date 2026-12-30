import 'package:docs_example/design/design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

/// How much of [finder]'s widget reaches the screen: the product of every
/// opacity above it — 0 for one that is built but not seen (a placeholder
/// keeping its room), 1 for one fully there.
double seen(WidgetTester tester, Finder finder) {
  final found = finder.evaluate();
  if (found.isEmpty) return 0;
  var opacity = 1.0;
  found.first.visitAncestorElements((ancestor) {
    final render = ancestor.renderObject;
    if (render is RenderAnimatedOpacity) opacity *= render.opacity.value;
    if (render is RenderOpacity) opacity *= render.opacity;
    return opacity > 0;
  });
  return opacity;
}

/// Pumps [total] in steps of [step], calling [each] after every step.
Future<void> pumpFor(
  WidgetTester tester,
  Duration total, {
  Duration step = const Duration(milliseconds: 10),
  void Function(Duration at)? each,
}) async {
  var at = Duration.zero;
  while (at < total) {
    await tester.pump(step);
    at += step;
    each?.call(at);
  }
}

/// A region that loads: [AppPending] over [pending], showing "Loaded" — or
/// the empty state, when the load found nothing.
class _Region extends StatelessWidget {
  const new({required this.pending, this.empty = false});

  final ValueListenable<bool> pending;
  final bool empty;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: pending,
    builder: (context, pending, _) => AppPending(
      pending: pending,
      label: 'Loading the list',
      builder: (_) => empty
          ? const AppEmptyState(icon: LucideIcons.listTodo, title: 'Nothing')
          : const Text('Loaded'),
    ),
  );
}

void main() {
  final stamp = find.byType(AppLoadingStamp);

  group('a region that loads (AppPending)', () {
    testWidgets('a load that ends within the delay shows no indicator at any '
        'frame, and its content at once — not faded in', (tester) async {
      final pending = ValueNotifier(true);
      await pumpDesign(tester, _Region(pending: pending), reducedMotion: false);
      expect(seen(tester, stamp), 0);
      await pumpFor(
        tester,
        const Duration(milliseconds: 30),
        each: (_) => expect(seen(tester, stamp), 0),
      );

      pending.value = false;
      await tester.pump();
      expect(seen(tester, find.text('Loaded')), 1);
      expect(stamp, findsNothing);
      await pumpFor(
        tester,
        const Duration(seconds: 1),
        each: (_) => expect(seen(tester, stamp), 0),
      );
    });

    testWidgets('a load of 2 s shows the loading stamp after the delay and '
        'the content after it, cross-faded', (tester) async {
      final pending = ValueNotifier(true);
      await pumpDesign(tester, _Region(pending: pending), reducedMotion: false);

      await pumpFor(
        tester,
        AppMotion.pendingDelay - const Duration(milliseconds: 10),
        each: (_) => expect(seen(tester, stamp), 0),
      );
      await tester.pump(const Duration(milliseconds: 10));
      await tester.pump(AppMotion.fast);
      expect(seen(tester, stamp), 1);
      expect(find.text('Loading the list'.toUpperCase()), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1700));
      expect(seen(tester, stamp), 1);
      pending.value = false;
      await tester.pump();
      await tester.pump(AppMotion.base ~/ 2);
      // Halfway: both, one fading out and one fading in.
      expect(seen(tester, stamp), inExclusiveRange(0, 1));
      expect(seen(tester, find.text('Loaded')), inExclusiveRange(0, 1));
      await tester.pump(AppMotion.base);
      await tester.pump();
      expect(stamp, findsNothing);
      expect(seen(tester, find.text('Loaded')), 1);
    });

    testWidgets('an indicator that shows stays the minimum, however soon the '
        'load ends', (tester) async {
      final pending = ValueNotifier(true);
      await pumpDesign(tester, _Region(pending: pending), reducedMotion: false);
      await tester.pump(AppMotion.pendingDelay);
      await tester.pump(AppMotion.fast);
      expect(seen(tester, stamp), 1);

      // It ends 100 ms after it showed: the stamp stays until the minimum.
      await tester.pump(const Duration(milliseconds: 10));
      pending.value = false;
      await pumpFor(
        tester,
        AppMotion.pendingMinimum -
            AppMotion.fast -
            const Duration(milliseconds: 30),
        each: (_) {
          expect(seen(tester, stamp), 1);
          expect(find.text('Loaded'), findsNothing);
        },
      );
      await tester.pump(const Duration(milliseconds: 40));
      // The cross-fade: a controller is done one tick after its duration.
      await tester.pump(AppMotion.base * 2);
      await tester.pump();
      expect(stamp, findsNothing);
      expect(seen(tester, find.text('Loaded')), 1);
    });

    testWidgets('the empty state is only what a finished load found — never '
        'a frame on the way', (tester) async {
      final pending = ValueNotifier(true);
      await pumpDesign(
        tester,
        _Region(pending: pending, empty: true),
        reducedMotion: false,
      );
      await pumpFor(
        tester,
        const Duration(seconds: 1),
        each: (_) => expect(find.byType(AppEmptyState), findsNothing),
      );
      pending.value = false;
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(AppEmptyState), findsOneWidget);
    });

    testWidgets('read again, the content that is there stays through the '
        'delay: no blank frame', (tester) async {
      final pending = ValueNotifier(false);
      await pumpDesign(tester, _Region(pending: pending), reducedMotion: false);
      expect(seen(tester, find.text('Loaded')), 1);

      pending.value = true;
      await pumpFor(
        tester,
        const Duration(milliseconds: 150),
        each: (_) => expect(seen(tester, find.text('Loaded')), 1),
      );
      pending.value = false;
      await pumpFor(
        tester,
        const Duration(seconds: 1),
        each: (_) {
          expect(seen(tester, find.text('Loaded')), 1);
          expect(seen(tester, stamp), 0);
        },
      );
    });

    testWidgets('the placeholder keeps its room from the start: nothing '
        'below it moves when the stamp comes', (tester) async {
      final pending = ValueNotifier(true);
      await pumpDesign(
        tester,
        Column(
          children: [
            _Region(pending: pending),
            const Text('Below'),
          ],
        ),
        reducedMotion: false,
      );
      final before = tester.getRect(find.text('Below'));
      await tester.pump(AppMotion.pendingDelay);
      await tester.pump(AppMotion.fast);
      expect(seen(tester, stamp), 1);
      expect(tester.getRect(find.text('Below')), before);
    });
  });

  group('a settled value (AppSettled, the status pill)', () {
    Widget pill(AppConnection connection) =>
        Center(child: AppStatusPill(connection: connection, pending: 2));

    /// What the pill says, to a screen reader.
    String said(WidgetTester tester) =>
        tester.getSemantics(find.byType(AppStatusPill)).label;

    testWidgets('Online → Syncing → Online within 100 ms is one settled '
        'state: the pill never says Syncing', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        pill(AppConnection.online),
        reducedMotion: false,
      );
      expect(said(tester), 'Online, 2 waiting');

      await pumpDesign(
        tester,
        pill(AppConnection.syncing),
        reducedMotion: false,
      );
      await tester.pump(const Duration(milliseconds: 60));
      expect(said(tester), 'Online, 2 waiting');
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await pumpDesign(
        tester,
        pill(AppConnection.online),
        reducedMotion: false,
      );
      await pumpFor(
        tester,
        const Duration(seconds: 1),
        each: (_) {
          expect(said(tester), 'Online, 2 waiting');
          expect(find.byType(CircularProgressIndicator), findsNothing);
        },
      );
      semantics.dispose();
    });

    testWidgets('a sync that lasts says Syncing after the delay, and keeps '
        'saying it the minimum after it ended', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        pill(AppConnection.online),
        reducedMotion: false,
      );
      await pumpDesign(
        tester,
        pill(AppConnection.syncing),
        reducedMotion: false,
      );
      await tester.pump(AppMotion.pendingDelay);
      expect(said(tester), 'Syncing, 2 waiting');
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 100));
      await pumpDesign(
        tester,
        pill(AppConnection.online),
        reducedMotion: false,
      );
      await pumpFor(
        tester,
        AppMotion.pendingMinimum - const Duration(milliseconds: 110),
        each: (_) => expect(said(tester), 'Syncing, 2 waiting'),
      );
      await tester.pump(const Duration(milliseconds: 20));
      expect(said(tester), 'Online, 2 waiting');
      semantics.dispose();
    });

    testWidgets('the pill\'s sentence is settled with its state: a quick '
        'sync never changes it', (tester) async {
      Widget withReason(AppConnection connection, String reason) => Center(
        child: AppStatusPill(connection: connection, tooltip: reason),
      );
      String reason() =>
          tester.widget<AppTooltip>(find.byType(AppTooltip)).message;
      await pumpDesign(
        tester,
        withReason(AppConnection.online, 'Live updates on'),
        reducedMotion: false,
      );
      await pumpDesign(
        tester,
        withReason(AppConnection.syncing, 'Syncing with the server…'),
        reducedMotion: false,
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(reason(), 'Live updates on');
      await pumpDesign(
        tester,
        withReason(AppConnection.online, 'Live updates on'),
        reducedMotion: false,
      );
      await pumpFor(
        tester,
        const Duration(milliseconds: 600),
        each: (_) => expect(reason(), 'Live updates on'),
      );

      await pumpDesign(
        tester,
        withReason(AppConnection.syncing, 'Syncing with the server…'),
        reducedMotion: false,
      );
      await tester.pump(AppMotion.pendingDelay);
      expect(reason(), 'Syncing with the server…');
    });

    testWidgets('Syncing → Online → Syncing while it shows never flips', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        pill(AppConnection.syncing),
        reducedMotion: false,
      );
      expect(said(tester), 'Syncing, 2 waiting');
      await tester.pump(const Duration(milliseconds: 500));
      await pumpDesign(
        tester,
        pill(AppConnection.online),
        reducedMotion: false,
      );
      // The minimum has passed: the new state shows at once.
      expect(said(tester), 'Online, 2 waiting');

      await pumpDesign(
        tester,
        pill(AppConnection.syncing),
        reducedMotion: false,
      );
      await tester.pump(AppMotion.pendingDelay);
      await pumpDesign(
        tester,
        pill(AppConnection.online),
        reducedMotion: false,
      );
      await tester.pump(const Duration(milliseconds: 50));
      await pumpDesign(
        tester,
        pill(AppConnection.syncing),
        reducedMotion: false,
      );
      await pumpFor(
        tester,
        const Duration(milliseconds: 600),
        each: (_) => expect(said(tester), 'Syncing, 2 waiting'),
      );
      semantics.dispose();
    });
  });

  group('a button that waits for its work (AppPendingBuilder + '
      'AppButtonProgress)', () {
    Widget button(bool busy) => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppPendingBuilder(
            pending: busy,
            builder: (context, busy) => FilledButton.icon(
              onPressed: busy ? null : () {},
              icon: AppButtonProgress(
                busy: busy,
                child: const Icon(LucideIcons.upload),
              ),
              label: const Text('Send now'),
            ),
          ),
          const Text('Below'),
        ],
      ),
    );

    FilledButton filled(WidgetTester tester) =>
        tester.widget<FilledButton>(find.byType(FilledButton));

    testWidgets('work that ends within the delay leaves the button as it '
        'was: never disabled, no spinner', (tester) async {
      await pumpDesign(tester, button(false), reducedMotion: false);
      final rect = tester.getRect(find.byType(FilledButton));
      await pumpDesign(tester, button(true), reducedMotion: false);
      await pumpFor(
        tester,
        const Duration(milliseconds: 30),
        each: (_) {
          expect(filled(tester).onPressed, isNotNull);
          expect(find.byType(CircularProgressIndicator), findsNothing);
        },
      );
      await pumpDesign(tester, button(false), reducedMotion: false);
      await pumpFor(
        tester,
        const Duration(seconds: 1),
        each: (_) {
          expect(filled(tester).onPressed, isNotNull);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(tester.getRect(find.byType(FilledButton)), rect);
        },
      );
    });

    testWidgets('work of a second shows its progress in the button, in '
        'place — the button keeps its size, nothing below moves', (
      tester,
    ) async {
      await pumpDesign(tester, button(false), reducedMotion: false);
      final rect = tester.getRect(find.byType(FilledButton));
      final below = tester.getRect(find.text('Below'));
      await pumpDesign(tester, button(true), reducedMotion: false);
      await tester.pump(AppMotion.pendingDelay);

      expect(filled(tester).onPressed, isNull);
      final spinner = find.byType(CircularProgressIndicator);
      expect(spinner, findsOneWidget);
      expect(
        find.descendant(of: find.byType(FilledButton), matching: spinner),
        findsOneWidget,
        reason: 'in the button, where its icon was',
      );
      expect(
        tester.getCenter(spinner),
        tester.getCenter(find.byIcon(LucideIcons.upload)),
      );
      expect(tester.getRect(find.byType(FilledButton)), rect);
      expect(tester.getRect(find.text('Below')), below);

      await tester.pump(const Duration(milliseconds: 800));
      await pumpDesign(tester, button(false), reducedMotion: false);
      await tester.pump();
      expect(filled(tester).onPressed, isNotNull);
      expect(spinner, findsNothing);
      expect(tester.getRect(find.byType(FilledButton)), rect);
    });

    testWidgets('with reduced motion the progress is a still icon', (
      tester,
    ) async {
      await pumpDesign(tester, button(true));
      await tester.pump(AppMotion.pendingDelay);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(LucideIcons.loaderCircle), findsOneWidget);
    });
  });

  group('a surface whose content changes height (AppAnimatedBody)', () {
    Widget body({required double height, double width = 300}) => Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        child: AppAnimatedBody(
          child: SizedBox(height: height, child: const Placeholder()),
        ),
      ),
    );

    double heightOf(WidgetTester tester) =>
        tester.getSize(find.byType(AppAnimatedBody)).height;

    testWidgets('grows over the design\'s duration: mid-way it is between '
        'the two heights', (tester) async {
      await pumpDesign(tester, body(height: 100), reducedMotion: false);
      expect(heightOf(tester), 100);

      await pumpDesign(tester, body(height: 300), reducedMotion: false);
      expect(heightOf(tester), 100);
      await tester.pump(AppMotion.base ~/ 2);
      expect(heightOf(tester), inExclusiveRange(100, 300));
      await tester.pump(AppMotion.base);
      expect(heightOf(tester), 300);

      await pumpDesign(tester, body(height: 50), reducedMotion: false);
      await tester.pump(AppMotion.base ~/ 2);
      expect(heightOf(tester), inExclusiveRange(50, 300));
      await tester.pumpAndSettle();
      expect(heightOf(tester), 50);
    });

    testWidgets('new room — a resize — is followed at once', (tester) async {
      await pumpDesign(tester, body(height: 100), reducedMotion: false);
      await pumpDesign(
        tester,
        body(height: 200, width: 200),
        reducedMotion: false,
      );
      expect(heightOf(tester), 200);
    });

    testWidgets('with reduced motion a change is at once', (tester) async {
      await pumpDesign(tester, body(height: 100));
      await pumpDesign(tester, body(height: 300));
      expect(heightOf(tester), 300);
    });
  });

  testWidgets('a sheet whose loader gives way to what it loaded grows to it '
      'smoothly', (tester) async {
    final loaded = ValueNotifier(false);
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => FilledButton(
          onPressed: () => Navigator.of(context).push(
            AppSheetRoute<void>(
              child: ValueListenableBuilder<bool>(
                valueListenable: loaded,
                builder: (context, loaded, _) => AppPending(
                  pending: !loaded,
                  builder: (_) => Column(
                    children: [
                      for (var i = 0; i < 8; i++)
                        SizedBox(height: 40, child: Text('Field $i')),
                    ],
                  ),
                ),
              ),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
      reducedMotion: false,
    );
    await tester.tap(find.text('Open'));
    // The sheet slides in; its loading stamp spins from 200 ms on.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(AppLoadingStamp), findsOneWidget);
    final small = tester.getSize(find.byType(AppSheetSurface)).height;

    loaded.value = true;
    await tester.pump();
    await tester.pump(AppMotion.base ~/ 2);
    final between = tester.getSize(find.byType(AppSheetSurface)).height;
    await tester.pumpAndSettle();
    final tall = tester.getSize(find.byType(AppSheetSurface)).height;
    expect(tall, greaterThan(small + 200));
    expect(between, inExclusiveRange(small, tall));
  });

  testWidgets('a toast sent as a sheet closes waits for it to be gone', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => FilledButton(
          onPressed: () => Navigator.of(context).push(
            AppSheetRoute<void>(
              child: Builder(
                builder: (sheet) => FilledButton(
                  onPressed: () {
                    // What a form's Save does: close, then say so.
                    Navigator.of(sheet).pop();
                    AppToast.show(sheet, 'Saved');
                  },
                  child: const Text('Save'),
                ),
              ),
            ),
          ),
          child: const Text('Open'),
        ),
      ),
      reducedMotion: false,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final sheet = ModalRoute.of(tester.element(find.text('Save')))!;
    await tester.tap(find.text('Save'));
    await tester.pump();
    // Frame by frame: the toast comes only once the sheet is out of sight —
    // the last hundredth of its spring is not seen.
    double? openWhenToastCame;
    for (var i = 0; i < 120 && openWhenToastCame == null; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (find.byType(AppToastCard).evaluate().isNotEmpty) {
        openWhenToastCame = sheet.animation!.value;
      }
    }
    expect(openWhenToastCame, isNotNull, reason: 'the toast came');
    expect(openWhenToastCame, lessThanOrEqualTo(0.01));
    expect(find.text('Saved'), findsOneWidget);

    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('with nothing over the page, a toast shows in the same frame', (
    tester,
  ) async {
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => FilledButton(
          onPressed: () => AppToast.show(context, 'Copied'),
          child: const Text('Copy'),
        ),
      ),
      reducedMotion: false,
    );
    expect(AppOverPage.closing, isFalse);
    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(find.text('Copied'), findsOneWidget);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
  });

  group('a scenario\'s verdict (AppResultRow)', () {
    Widget row(AppResultState state, {String? details, bool runnable = true}) =>
        SizedBox(
          width: 360,
          child: AppResultRow(
            id: 'S3',
            title: 'Two devices edit one todo, and nothing is lost on the way',
            state: state,
            details: details,
            onRun: runnable ? () {} : null,
          ),
        );

    testWidgets('a quick run goes from its last verdict to the next one: no '
        'RUNNING between, the evidence never taken away', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        row(AppResultState.pass, details: 'first run'),
        reducedMotion: false,
        scroll: true,
      );
      final title = tester.getRect(find.textContaining('Two devices'));
      final button = tester.getRect(find.byType(OutlinedButton));

      await pumpDesign(
        tester,
        row(AppResultState.running, runnable: false),
        reducedMotion: false,
        scroll: true,
      );
      await pumpFor(
        tester,
        const Duration(milliseconds: 50),
        each: (_) {
          expect(find.bySemanticsLabel('S3 result: PASS'), findsOneWidget);
          expect(find.text('first run'), findsOneWidget);
        },
      );
      await pumpDesign(
        tester,
        row(AppResultState.fail, details: 'second run'),
        reducedMotion: false,
        scroll: true,
      );
      await tester.pump();
      expect(find.bySemanticsLabel('S3 result: FAIL'), findsOneWidget);
      expect(find.byType(AppLoadingStamp), findsNothing);
      expect(tester.getRect(find.textContaining('Two devices')), title);
      expect(tester.getRect(find.byType(OutlinedButton)).size, button.size);
      semantics.dispose();
    });

    testWidgets('a run that lasts says RUNNING, with the spinner in its '
        'button; the title never moves', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpDesign(
        tester,
        row(AppResultState.notRun),
        reducedMotion: false,
        scroll: true,
      );
      final title = tester.getRect(find.textContaining('Two devices'));
      await pumpDesign(
        tester,
        row(AppResultState.running, runnable: false),
        reducedMotion: false,
        scroll: true,
      );
      await tester.pump(AppMotion.pendingDelay);
      expect(find.bySemanticsLabel('S3 result: RUNNING'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(OutlinedButton),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(tester.getRect(find.textContaining('Two devices')), title);
      semantics.dispose();
    });
  });
}
