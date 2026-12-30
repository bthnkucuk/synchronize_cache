import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/core/message/toast_chrome.dart';
import 'package:docs_example/design/design.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final class _Detailed extends Message with HasToastDetail {
  new(super.localized, {required this.detail})
    : super(importance: MessageImportance.success);

  @override
  final String detail;
}

/// Lets every toast time out and every zentoast timer run.
Future<void> _finish(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(seconds: 2));
  }
  await tester.pumpAndSettle();
}

/// The one place that shows every sent message: `ToastChrome`, over every
/// navigator — ire's toast chrome over the `MessageSink`.
void main() {
  Future<void> pumpChrome(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => ToastChrome(child: child!),
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
  }

  testWidgets('a message sent through the sink shows as a toast of its '
      'importance, with its detail', (tester) async {
    await pumpChrome(tester);

    _Detailed('Synced', detail: '2 sent, 1 received').send();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final card = tester.widget<AppToastCard>(find.byType(AppToastCard));
    expect(card.message, 'Synced');
    expect(card.detail, '2 sent, 1 received');
    expect(card.kind, AppToastKind.success);
    await _finish(tester);
    expect(find.byType(AppToastCard), findsNothing);
  });

  testWidgets('the same message sent twice shows twice; an empty one shows '
      'nothing', (tester) async {
    await pumpChrome(tester);

    const message = Message('Sync failed');
    MessageSink.add(message);
    await tester.pump();
    MessageSink.add(message);
    await tester.pump();
    MessageSink.add(const Message('', importance: MessageImportance.empty));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(AppToastCard), findsNWidgets(2));
    await _finish(tester);
  });
}
