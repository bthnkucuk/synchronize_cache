import 'package:docs_example/core/leave_guard.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:flutter_test/flutter_test.dart';

/// App review 2026-09-28 #10: an edit not saved yet — a draft of a demo
/// tab — was lost without a word by a refresh or a closed browser tab,
/// while closing the tab in the app asked first.
void main() {
  test('a draft that is not saved makes leaving the page ask first; none '
      'lets it go', () async {
    final drafts = DemoDrafts();
    addTearDown(drafts.close);
    bool Function()? asks;
    final guard = LeaveGuard(
      unsaved: () => drafts.value.isNotEmpty,
      attach: (ask) {
        asks = ask;
        return () => asks = null;
      },
    );

    expect(asks!(), isFalse);

    drafts.put(
      '/app/todos/42',
      const DemoDraft(label: 'Call Ann', values: 'edited'),
    );
    expect(asks!(), isTrue);

    drafts.discard('/app/todos/42');
    expect(asks!(), isFalse);

    guard.dispose();
    expect(asks, isNull, reason: 'the page listens no more');
  });

  test('off the web there is nothing to attach to', () {
    final guard = LeaveGuard.ofPlatform(unsaved: () => true);
    expect(guard.dispose, returnsNormally);
  });
}
