import 'package:bloc_signals/bloc_signals.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/docs_bundle.dart';
import '../helpers/test_app.dart';

/// Every state container the demo's screens make carries a literal name of
/// its own — `SignalOptions(name: …)` — which a release build keeps: the
/// web's release build minifies type names, and a log line saying
/// `minified:hX closed` says nothing. The containers the site had before
/// the demo's screens are named where the site's polish round lives
/// ([_namedElsewhere]).
void main() {
  late DocsTestBundle bundle;
  setUpAll(() => bundle = DocsTestBundle.load());

  testWidgets('every state container the demo makes on its way through its '
      'screens has a name of its own', (tester) async {
    final names = _Names();
    final previous = BlocSignalObserver.observer;
    BlocSignalObserver.observer = names;
    addTearDown(() => BlocSignalObserver.observer = previous);

    final app = TestApp(bundle: bundle, signedIn: 'alice');
    await app.pump(tester, location: '/app/todos');
    // Tall, so every page builds all it lists: the Search lab's cards too.
    tester.view.physicalSize = const Size(1440, 6000);
    await app.settle(tester);

    for (final location in [
      '/app/todos/42',
      '/app/todos/new',
      '/app/todos/42/sync',
      '/app/todos/42/conflict',
      '/app/notes/7',
      '/app/notes/new',
      '/app/search?q=harbour',
      '/app/search/items/quotes/q1',
      '/app/lab',
      '/app/lab/search',
      '/app/lab/search/new',
      '/app/lab/sync',
      '/app/lab/users',
      '/app/lab/cases',
      '/app/lab/cases/preferences',
      '/app/sync-log/0192f0c4-no-such-run',
      '/app/sync-log',
      '/app/sync',
      '/app/user',
      '/app/users/new',
      '/app/todos',
    ]) {
      await TestApp.drive(
        tester,
        app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(location)),
      );
      await app.settle(tester);
    }
    // Signed out: the sign-in, with its field.
    await TestApp.drive(tester, app.session.signOut());
    await app.settle(tester);

    expect(names.named, containsAll(_ours));
    expect(
      {for (final type in names.unnamed) '$type'}.difference(_namedElsewhere),
      isEmpty,
    );

    await app.close(tester);
  });
}

/// The names the demo's own containers give themselves.
const _ours = {
  'SessionCubit',
  'SyncRunLog',
  'SyncLogShown',
  'CasesCubit',
  'UserNameFieldCubit',
  'DemoWindowCubit',
  'DemoDrafts',
  'DemoStripCubit',
  'DemoCountsCubit',
  'DemoToastsCubit',
  'DemoConflictCubit',
  'SyncStatusCubit',
  'ClockCubit',
  'ItemSyncStateCubit',
  'TodosCubit',
  'TodoCubit',
  'TodoFormCubit',
  'ConflictCubit',
  'NotesCubit',
  'NoteCubit',
  'NoteFormCubit',
  'SearchCubit',
  'SearchFieldCubit',
  'SearchItemLoad',
  'IndexStateCubit',
  'SearchLabRunner',
  'SearchLabEventsCubit',
  'LabCubit',
  'LabStuckCubit',
  'LabNewItemCubit',
  'ScenariosCubit',
};

/// The site's containers from before the demo's screens, which the polish
/// round names on its own branch (the toast chrome's stream of sent
/// messages is its `SentMessages`).
const _namedElsewhere = {
  'ThemeModeCubit',
  'DocsIndex',
  'DocsSearchFieldCubit',
  'StreamBlocSignal<_Sent?>',
  'SyncService',
  'SyncLog',
  'NetworkSwitch',
  'LiveUpdates',
  'ConflictHandler',
  'ItemSyncStateStore',
};

/// Records the name of every state container made while it is the
/// observer, and the type of every one without a name of its own.
final class _Names extends BlocSignalObserver {
  final named = <String>{};
  final unnamed = <Type>{};

  @override
  void onCreate(BlocSignalBase<dynamic> bloc) {
    final name = bloc.state.name;
    if (name == null || name == '${bloc.runtimeType}.state') {
      unnamed.add(bloc.runtimeType);
    } else {
      named.add(name);
    }
  }
}
