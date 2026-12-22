import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:et_smartglass/widgets/result_card.dart';

void main() {
  Widget buildCard({required String text, required String type}) {
    return MaterialApp(
      home: Scaffold(
        body: ResultCard(text: text, type: type),
      ),
    );
  }

  testWidgets('shows result text for describe type', (tester) async {
    await tester.pumpWidget(
      buildCard(text: 'A busy street with people walking.', type: 'describe'),
    );
    expect(find.text('A busy street with people walking.'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  });

  testWidgets('shows result text for read type', (tester) async {
    await tester.pumpWidget(buildCard(text: 'STOP', type: 'read'));
    expect(find.text('STOP'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  });

  testWidgets('shows error icon for error type', (tester) async {
    await tester.pumpWidget(
      buildCard(text: 'Connection timed out.', type: 'error'),
    );
    expect(find.text('Connection timed out.'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
  });

  testWidgets('has correct semantics label for result', (tester) async {
    await tester.pumpWidget(buildCard(text: 'A cat sitting.', type: 'ask'));
    final semantics = tester.getSemantics(find.byType(ResultCard));
    expect(semantics.label, contains('Result:'));
  });

  testWidgets('has correct semantics label for error', (tester) async {
    await tester.pumpWidget(buildCard(text: 'Server error.', type: 'error'));
    final semantics = tester.getSemantics(find.byType(ResultCard));
    expect(semantics.label, contains('Error:'));
  });
}
