import 'package:docs_example/core/app_away.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Case L4's way of taking the app away: through the binding, as the
/// framework reports a browser tab hidden and shown again — every observer
/// hears it, as every observer hears the real one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Heard heard;

  setUp(() {
    heard = _Heard();
    WidgetsBinding.instance.addObserver(heard);
    addTearDown(() => WidgetsBinding.instance.removeObserver(heard));
  });

  test('whileAway: inactive, hidden — what it does meanwhile — then, a '
      'moment later, inactive, resumed', () async {
    late List<AppLifecycleState> meanwhile;

    await whileAway(() async => meanwhile = [...heard.states]);

    expect(meanwhile, [AppLifecycleState.inactive, AppLifecycleState.hidden]);
    expect(heard.states, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(WidgetsBinding.instance.lifecycleState, AppLifecycleState.resumed);
  });

  test('whileAway brings the app back also when what it did meanwhile '
      'failed', () async {
    await expectLater(
      whileAway<void>(() async => throw StateError('nope')),
      throwsStateError,
    );

    expect(heard.states.last, AppLifecycleState.resumed);
  });

  test('a glance away is inactive and back: the app never leaves the '
      'screen', () async {
    await glanceAway();

    expect(heard.states, [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
  });
}

final class _Heard with WidgetsBindingObserver {
  final states = <AppLifecycleState>[];

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => states.add(state);
}
