import 'package:flutter_test/flutter_test.dart';
import 'package:claude_limit_tracker/main.dart';

void main() {
  testWidgets('Dashboard renders Claude midnight UI', (WidgetTester tester) async {
    await tester.pumpWidget(const ClaudeLimitApp());
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('Weekly'), findsOneWidget);
    expect(find.text('5 Hours'), findsOneWidget);
    expect(find.text('Quick Stats'), findsOneWidget);
  });
}
