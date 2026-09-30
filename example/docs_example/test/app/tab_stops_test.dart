import 'dart:ui' show CheckedState, Tristate;

import 'package:docs_example/database/tables/notes.drift.dart';
import 'package:docs_example/database/tables/todos.drift.dart';
import 'package:docs_example/features/notes/model/note.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync_log/data/sync_run_store.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:docs_example/features/todos/model/todo.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart'
    show SyncTrigger;

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';
import '../helpers/web_a11y.dart';

/// QA round 6's A11Y-3 — the tree check: on every main surface of the app,
/// walked with Tab the way a browser with its accessibility tree on walks
/// it ([WebA11y]), every stop of Flutter's focus is the element with the
/// browser's focus, and it has a name; and no button of the tree is
/// nameless.
///
/// Round 5's N35 (the title bar's pills) and round 6's N39 (the rows' sync
/// chip) were one pattern: a control drawn under `excludeSemantics` — one
/// node with its words and its tap, and none of the focus flags of the
/// ink well inside — is a Tab stop of Flutter's the browser cannot follow:
/// its focus stays on the element before, a screen reader hears nothing,
/// and whatever the control opens has no element to give the focus back
/// to. N42 was the other half: a gesture detector's secondary tap made a
/// tap action that does nothing, on a nameless node of its own. And a
/// `SelectionArea` was a stop with no node at all (`AppSelectionArea`).
///
/// Green, the file runs in about 15 seconds: a walk comes round in a few
/// dozen stops. A walk that never comes round goes on for 300 — the first
/// run, on the unfixed app, took 45 minutes.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  const run = '0192f0c4-7b1e-7cc3-9a52-1c2d3e4f5a6b';

  /// Two todos, two notes and a run of the sync log.
  Future<void> seed(Session session) async {
    final db = session.db;
    final now = DateTime.utc(2026, 9, 29, 10);
    for (final (index, title) in ['alpha', 'beta'].indexed) {
      await db
          .into(db.todos)
          .insert(
            Todo(
              id: 'todo-$index',
              userId: 'alice',
              title: title,
              updatedAt: now,
            ).toInsertable(),
          );
      await db
          .into(db.notes)
          .insert(
            Note(
              id: 'note-$index',
              userId: 'alice',
              title: 'note $title',
              updatedAt: now,
            ).toInsertable(),
          );
    }
    await SyncRunStore(db).save(
      SyncRun(
        id: run,
        trigger: SyncTrigger.manual,
        kinds: const {'todos'},
        push: true,
        pull: true,
        startedAt: now,
        endedAt: now.add(const Duration(milliseconds: 40)),
        device: 'A',
      ),
      keep: 50,
    );
  }

  bool named(SemanticsData data) => [
    data.label,
    data.tooltip,
    data.value,
    data.hint,
  ].any((words) => words.trim().isNotEmpty);

  String describe(SemanticsNode node) {
    final data = node.getSemanticsData();
    final name = [
      data.label,
      data.tooltip,
    ].firstWhere((words) => words.isNotEmpty, orElse: () => '');
    final focusable = data.flagsCollection.isFocused != Tristate.none;
    return 'node ${node.id} "${name.replaceAll('\n', ' ')}"'
        '${focusable ? '' : ' (not focusable)'}';
  }

  bool focusable(SemanticsNode node) =>
      node.getSemanticsData().flagsCollection.isFocused != Tristate.none;

  /// The node [focus] is told on: the element of the page that stands for
  /// the stop. From the render object of the focus's widget: the first node
  /// at or above it, as `tester.getSemantics` finds it (a control's focus
  /// merged into its node) — or, when that one does not tell the focus, the
  /// first focusable node below it: a control that tells its focus on a
  /// node of its own under its `Focus` (Flutter's `Slider`). Read from the
  /// render tree, not by a finder over the whole element tree at each stop.
  SemanticsNode? nodeOf(FocusNode focus) {
    final object = focus.context?.findRenderObject();
    if (object == null) return null;
    RenderObject? up = object;
    var above = up.debugSemantics;
    while (up != null && (above == null || above.isMergedIntoParent)) {
      up = up.parent;
      above = up?.debugSemantics;
    }
    if (above != null && focusable(above)) return above;
    SemanticsNode? below;
    void visit(RenderObject child) {
      if (below != null) return;
      final node = child.debugSemantics;
      if (node != null && !node.isMergedIntoParent && focusable(node)) {
        below = node;
        return;
      }
      child.visitChildren(visit);
    }

    object.visitChildren(visit);
    return below ?? above;
  }

  /// Presses Tab until Flutter's focus comes round, and says every stop
  /// the browser's focus is not on, or that has no name.
  Future<List<String>> walk(WidgetTester tester, WebA11y web) async {
    final problems = <String>[];
    final seen = <FocusNode>{};
    for (var stop = 1; stop <= 300; stop++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await web.settle(frames: 4, step: WebA11y.frame);
      final focus = FocusManager.instance.primaryFocus;
      final node = focus == null ? null : nodeOf(focus);
      if (focus == null || node == null) {
        problems.add('Tab $stop: the focus on no node ($focus)');
        continue;
      }
      if (!seen.add(focus)) return problems;
      final what =
          '${describe(node)}, the focus of '
          '${focus.context?.widget.runtimeType} "${focus.debugLabel ?? ''}"';
      if (web.domFocus != node.id) {
        problems.add(
          'Tab $stop: $what — the browser\'s focus is on '
          '${web.domFocusLabel ?? web.domFocus ?? 'the body'}',
        );
      } else if (!named(node.getSemanticsData())) {
        problems.add('Tab $stop: $what — no name');
      }
    }
    return [...problems, 'Tab never came round in 300 stops'];
  }

  /// Every button of the tree — a node that is one, or that a tap
  /// activates and is no other kind of control — without a name.
  List<String> namelessButtons(WidgetTester tester) {
    final root = tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!;
    final found = <String>[];
    void visit(SemanticsNode node) {
      final data = node.getSemanticsData();
      final flags = data.flagsCollection;
      final control =
          flags.isTextField ||
          flags.isSlider ||
          flags.isLink ||
          flags.isChecked != CheckedState.none ||
          flags.isToggled != Tristate.none;
      final button =
          flags.isButton || (data.hasAction(SemanticsAction.tap) && !control);
      if (button && !named(data)) {
        found.add('a nameless button: ${describe(node)} at ${node.rect}');
      }
      node.visitChildren((child) {
        if (!child.isMergedIntoParent) visit(child);
        return true;
      });
    }

    visit(root);
    return found;
  }

  for (final (url, screen, tall) in [
    ('/app/todos', TestScreen.desktop, false),
    ('/app/notes', TestScreen.desktop, false),
    ('/app/todos/todo-0', TestScreen.desktop, false),
    ('/app/notes/note-0', TestScreen.desktop, false),
    ('/app/todos/todo-0/sync', TestScreen.desktop, false),
    ('/app/sync', TestScreen.desktop, false),
    ('/app/sync-log', TestScreen.desktop, false),
    ('/app/sync-log/$run', TestScreen.desktop, false),
    ('/app/tables', TestScreen.desktop, false),
    ('/app/search', TestScreen.desktop, false),
    ('/app/lab', TestScreen.desktop, false),
    ('/app/lab/cases', TestScreen.desktop, false),
    ('/app/lab/sync', TestScreen.desktop, false),
    ('/app/todos?device=A&devices=B', TestScreen.desktop, false),
    ('/logs', TestScreen.desktop, false),
    ('/', TestScreen.desktop, true),
    ('/docs/quick-start', TestScreen.desktop, true),
    ('/design', TestScreen.desktop, true),
    ('/app/todos', TestScreen.phone, false),
    ('/app/todos/todo-0', TestScreen.phone, false),
  ]) {
    final desktop = screen == TestScreen.desktop;
    testWidgets(
      'A11Y-3: every Tab stop of $url (${screen.name}) is the element with '
      'the browser\'s focus, and named; no button there is nameless',
      (tester) async {
        final web = WebA11y(tester);
        final app = TestApp(
          bundle: bundle,
          signedIn: 'alice',
          signedInOn: const {'B': 'bob'},
        );
        await app.pump(tester, location: url, screen: screen, seed: seed);
        if (tall) {
          // The whole page laid out and on screen: a lazy page's stops are
          // all there, none off screen (that is Tab's scrolling, not this).
          tester.view.physicalSize = Size(screen.size.width, 30000);
          await app.settle(tester);
        }
        await web.settle(frames: 10, step: WebA11y.frame);

        final problems = [
          ...await walk(tester, web),
          ...namelessButtons(tester),
        ];
        expect(problems, isEmpty, reason: problems.join('\n'));
        expect(tester.takeException(), isNull);

        await TestApp.letToastsGo(tester);
        await app.close(tester);
        web.dispose();
      },
      // A desktop browser's platform, as QA's: a desktop's vertical lists
      // keep a scroll controller of their own.
      variant: desktop
          ? TargetPlatformVariant.only(TargetPlatform.macOS)
          : const DefaultTestVariant(),
    );
  }
}
