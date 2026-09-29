import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/features/docs/views/docs_index_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/talker.dart' show TalkerSettings;

/// The log of navigations (`logNavigations`): each URL the coordinator
/// commits, once, and nothing for what is no navigation.
void main() {
  late Talker talker;
  setUp(() {
    talker = Talker(
      settings: TalkerSettings(useHistory: true, useConsoleLogs: false),
    );
    DI.registerSingleton<Talker>(talker);
  });
  tearDown(() => DI.unregister<Talker>());

  List<String> routeLines() => [
    for (final line in talker.history)
      if (line.key == LogTopic.route.key) line.message ?? '',
  ];

  test('each navigation is written once, with how the history took it; a '
      'notification that is no navigation writes nothing', () async {
    final coordinator = AppCoordinator();
    addTearDown(coordinator.dispose);
    logNavigations(coordinator);

    await coordinator.navigate(LandingRoute());
    await coordinator.navigate(DocsIndexRoute());
    // The devtools shown: the coordinator notifies, nothing navigated.
    coordinator.toggleDevtools();

    expect(routeLines(), ['/ → /docs (push)', 'Devtools shown']);
  });
}
