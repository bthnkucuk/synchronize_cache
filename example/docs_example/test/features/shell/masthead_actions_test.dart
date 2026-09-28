import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The site as the reader uses it: a change made and queued — its count
/// coming onto the sync status pill — and the pill keeps its size at every
/// frame, the site's search trigger never moves.
///
/// A tap on the pill, and every state and count it can show, are in
/// `test/design/masthead_test.dart`: here a tap would start a real sync
/// (`SyncStatusCubit.syncNow`), after which the test app cannot be closed —
/// `syncNow` alone does that, pill or no pill.
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  for (final screen in [TestScreen.desktop, TestScreen.phone]) {
    testWidgets('on a ${screen.name}: a count coming onto the status pill '
        'moves nothing', (tester) async {
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await app.pump(tester, location: '/app/todos', screen: screen);
      await app.settle(tester);

      final pill = find.byType(AppStatusPill);
      final trigger = find.byType(AppSearchTrigger);
      expect(pill, findsOne);
      final size = tester.getSize(pill);
      final search = tester.getRect(trigger);
      final seen = <(AppConnection, int)>{};

      Future<void> frames(String when) async {
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final shown = tester.widget<AppStatusPill>(pill);
          seen.add((shown.connection, shown.pending));
          expect(tester.getSize(pill), size, reason: '$when, frame $i');
          expect(tester.getRect(trigger), search, reason: '$when, frame $i');
        }
      }

      await frames('nothing waiting');

      // A change queued: its count comes onto the pill.
      final session = DI.session.value.session!;
      await TestApp.drive(tester, session.todos.create(title: 'Oat milk'));
      await frames('a change queued');
      await app.settle(tester);
      await frames('waiting to be sent');

      expect(
        seen,
        containsAll([(AppConnection.online, 1), (AppConnection.online, 0)]),
      );
      expect(tester.takeException(), isNull);
      await app.close(tester);
    });
  }
}
