import 'package:flutter_test/flutter_test.dart';
import 'package:karaoke_host/main.dart';

void main() {
  testWidgets('Splash screen transitions to SingQ host screen', (tester) async {
    await tester.pumpWidget(const KaraokeHostApp());
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    expect(find.text('SingQ'), findsOneWidget);
    expect(find.text('Start Karaoke Server'), findsOneWidget);
    expect(find.text('Queue (0/30)'), findsOneWidget);
  });
}
