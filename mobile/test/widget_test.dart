import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/main.dart';

void main() {
  testWidgets('App launches and shows home screen', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ETSmartGlassApp());
    await tester.pumpAndSettle();
    expect(find.text('ET-SmartGlass'), findsOneWidget);
  });
}
