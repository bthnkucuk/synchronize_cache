import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/core/logging/talker_bloc_signal_observer.dart';
import 'package:docs_example/features/logs/data/log_store.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/cubit/user_name_field_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;
import 'package:talker/talker.dart';

import '../../helpers/docs_bundle.dart';
import '../../helpers/test_app.dart';

/// The state log names every cubit by a name of its own — a string literal,
/// which a release build keeps — and never by a type's name, which the web's
/// release build minifies (`DEBUG state minified:hX<minified:dS?> closed`).
void main() {
  late BlocSignalObserver? previous;
  setUp(() => previous = BlocSignalObserver.observer);
  tearDown(() => BlocSignalObserver.observer = previous);

  /// A log that keeps its lines, and the state observer writing to it.
  Talker logWith({required bool debug}) {
    final talker = Talker(
      settings: TalkerSettings(useHistory: true, useConsoleLogs: false),
    );
    BlocSignalObserver.observer = TalkerBlocSignalObserver(
      talker,
      debug: debug,
    );
    return talker;
  }

  List<String> stateLines(Talker talker) => [
    for (final line in talker.history)
      if (line.key == LogTopic.state.key) line.message ?? '',
  ];

  for (final debug in [true, false]) {
    test('${debug ? 'a debug' : 'a release'} build: a cubit is logged by its '
        'own name, created, failed and closed', () async {
      final talker = logWith(debug: debug);
      final probe = _Probe();
      probe.fail();
      await probe.close();
      expect(stateLines(talker), [
        'ProbeCubit created',
        'ProbeCubit failed',
        'ProbeCubit closed',
      ]);
      expect(stateLines(talker).join(), isNot(contains('_Probe')));
    });
  }

  test('a cubit without a name of its own is logged by its type in a debug '
      'build only — a release build never prints a type', () async {
    var talker = logWith(debug: true);
    await _Unnamed().close();
    expect(stateLines(talker), ['_Unnamed created', '_Unnamed closed']);

    talker = logWith(debug: false);
    await _Unnamed().close();
    expect(stateLines(talker), [
      'An unnamed state container created',
      'An unnamed state container closed',
    ]);
  });

  group('the app', () {
    late DocsTestBundle bundle;
    setUpAll(() => bundle = DocsTestBundle.load());

    testWidgets('every state container the app makes on its way through '
        'its screens has a name of its own', (tester) async {
      final names = _Names();
      BlocSignalObserver.observer = names;
      final app = TestApp(bundle: bundle, signedIn: 'alice');
      await TestApp.drive(tester, app.docsIndex.start());
      await app.pump(tester);
      log(LogTopic.sync, 'A line to open', level: LogLevel.warning);
      await app.settle(tester);
      final line = (await TestApp.drive(
        tester,
        app.logs.latest(const LogFilter()),
      )).first;

      // The demo first, and every sheet closed before it comes back (the
      // sign-out): while it is on screen the shell caps the width of every
      // section, and a sheet left open in one of them is laid out too
      // narrow — the shell's cap, reported with this round.
      for (final location in [
        '/app/todos',
        '/design/sort',
        '/',
        '/docs',
        '/docs/sync-engine',
        '/docs/quick-start/contents',
        '/search?q=cursor',
        '/logs',
        '/logs/filters?levels=warning',
        '/logs/${line.id}',
        '/logs',
      ]) {
        await TestApp.drive(
          tester,
          app.coordinator.routerDelegate.setNewRoutePath(Uri.parse(location)),
        );
        await app.settle(tester);
      }
      await TestApp.drive(tester, app.session.signOut());
      await app.settle(tester);

      expect(names.named, containsAll(_owned));
      // The session's two are named on the branch that rewrites them.
      expect(
        names.unnamed.difference({SessionCubit, UserNameFieldCubit}),
        isEmpty,
      );
      await app.close(tester);
    });
  });
}

/// Names the app's own state containers give themselves, among those a walk
/// through its screens makes.
const _owned = {
  'ThemeModeCubit',
  'SentMessages',
  'DocsIndex',
  'DocsManifestCubit',
  'DocPageCubit',
  'DocsOverviewCubit',
  'DocReadingPosition',
  'DesignSortPick',
  'QuickStartFile',
  'DocsSearchCubit',
  'SearchPaletteCubit',
  'RecentSearchesCubit',
  'LogsCubit',
  'LogFacetsCubit',
  'LogsFieldCubit',
  'LogEntryLoad',
  'SyncService',
  'SyncStatusCubit',
  'SyncLog',
  'NetworkSwitch',
  'LiveUpdates',
  'ConflictHandler',
  'ItemSyncStateStore',
};

/// Records the name of every state container made while it is the
/// observer, and the type of every one without a name.
final class _Names extends BlocSignalObserver {
  final named = <String>{};
  final unnamed = <Type>{};

  @override
  void onCreate(BlocSignalBase<dynamic> bloc) {
    final name = stateNameOf(bloc);
    if (name == null) {
      unnamed.add(bloc.runtimeType);
    } else {
      named.add(name);
    }
  }
}

/// A cubit whose name in the log is not its type's.
final class _Probe extends CubitSignal<int> {
  new()
    : super(initialState: 0, options: const SignalOptions(name: 'ProbeCubit'));

  void fail() => emitError(StateError('probe'), StackTrace.current);
}

final class _Unnamed extends CubitSignal<int> {
  new() : super(initialState: 0);
}
