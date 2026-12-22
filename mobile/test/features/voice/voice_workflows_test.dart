import 'dart:async';

import 'package:et_smartglass/core/router/app_router.dart';
import 'package:et_smartglass/features/ai_assistant/screens/ask_screen.dart';
import 'package:et_smartglass/features/ai_assistant/screens/describe_screen.dart';
import 'package:et_smartglass/features/voice/services/speech_input_service.dart';
import 'package:et_smartglass/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _VoiceInput implements ManagedVoiceInput {
  Completer<VoiceCommand?>? command;
  Completer<String?>? question;
  int cancellations = 0;

  @override
  Future<VoiceCommand?> listenForCommand() => (command = Completer()).future;

  @override
  Future<String?> listenForQuestion() => (question = Completer()).future;

  @override
  Future<void> cancel() async {
    cancellations++;
    if (command?.isCompleted == false) command!.complete(null);
    if (question?.isCompleted == false) question!.complete(null);
  }
}

void main() {
  testWidgets(
    'routes a voice command and places dictated Ask text in its field',
    (tester) async {
      final input = _VoiceInput();
      final router = createAppRouter(voiceInput: input);
      addTearDown(router.dispose);
      await tester.pumpWidget(ETSmartGlassApp(router: router));

      await tester.tap(find.text('Voice command'));
      await tester.pump();
      input.command!.complete(VoiceCommand.ask);
      await tester.pumpAndSettle();
      expect(find.byType(AskScreen), findsOneWidget);
      await tester.tap(find.text('Dictate question'));
      await tester.pump();
      input.question!.complete('What is on the table?');
      await tester.pumpAndSettle();
      expect(find.text('What is on the table?'), findsOneWidget);
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.controller.text, 'What is on the table?');

      await tester.tap(find.text('Dictate question'));
      await tester.pump();
      await tester.tap(find.text('Cancel listening'));
      await tester.pumpAndSettle();
      expect(input.cancellations, 1);
      expect(field.controller.text, 'What is on the table?');
    },
  );

  testWidgets('ignores a late voice command when Home is no longer current', (
    tester,
  ) async {
    final input = _VoiceInput();
    final router = createAppRouter(voiceInput: input);
    addTearDown(router.dispose);
    await tester.pumpWidget(ETSmartGlassApp(router: router));

    await tester.tap(find.text('Voice command'));
    await tester.pump();
    await tester.tap(find.text('Describe'));
    await tester.pumpAndSettle();
    input.command!.complete(VoiceCommand.ask);
    await tester.pumpAndSettle();
    expect(find.byType(DescribeScreen), findsOneWidget);
    expect(find.byType(AskScreen), findsNothing);
  });
}
