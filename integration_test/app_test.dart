import 'package:easilynoted/main.dart' as app;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Runs in the real app, on a device or simulator:
/// `flutter test integration_test -d <device>`
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the app starts on screen and keeps a note', (tester) async {
    await app.main();
    await tester.pumpAndSettle();
    expect(tester.view.physicalSize.shortestSide, greaterThan(0));
    final text = 'Test ${DateTime.now().microsecondsSinceEpoch}';
    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    expect(find.text(text), findsOneWidget);
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete note'));
    await tester.pumpAndSettle();
    expect(find.text(text), findsNothing);
  });
}
