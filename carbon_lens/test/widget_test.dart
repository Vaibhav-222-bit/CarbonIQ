import 'package:flutter_test/flutter_test.dart';
import 'package:carbon_lens/main.dart';

void main() {
  testWidgets('CarbonIQ opens the sign-in workspace', (tester) async {
    await tester.pumpWidget(const CarbonIQ());
    expect(find.text('CarbonIQ'), findsOneWidget);
    expect(find.text('Sign in to workspace'), findsOneWidget);
  });
}
