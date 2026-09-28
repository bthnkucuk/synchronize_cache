import 'package:flutter_test/flutter_test.dart';

/// A route opened over another — a sheet over a sheet, a dialog over a
/// sheet — must never make the one under it vanish while it is on screen:
/// the user sees the sheet they came from under the one they opened, and
/// back from it comes back to it.
///
/// Pumps [frames] frames [step] apart and checks, at every one, that
/// [below] is there as long as [above] is. A route that took the other's
/// place (`pushReplacement`) fails this: the Navigator keeps the replaced
/// one until the new one has finished coming in, then drops it in one
/// frame, under the new one.
Future<void> expectStaysUnder(
  WidgetTester tester, {
  required Finder below,
  required Finder above,
  int frames = 30,
  Duration step = const Duration(milliseconds: 50),
}) async {
  for (var frame = 0; frame < frames; frame++) {
    await tester.pump(step);
    if (above.evaluate().isEmpty) continue;
    expect(
      below,
      findsOneWidget,
      reason:
          'frame $frame (${step.inMilliseconds * (frame + 1)} ms): the route '
          'underneath vanished while the one over it was still on screen',
    );
  }
}
