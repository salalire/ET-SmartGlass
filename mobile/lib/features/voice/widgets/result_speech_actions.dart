import 'package:material_ui/material_ui.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';

class ResultSpeechActions extends StatelessWidget {
  final VoiceFeedbackPort voice;
  final String text;

  const ResultSpeechActions({
    super.key,
    required this.voice,
    required this.text,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: [
        TextButton.icon(
          onPressed: () => voice.speak(text),
          icon: const Icon(Icons.volume_up_outlined),
          label: const Text('Speak result'),
        ),
        TextButton.icon(
          onPressed: voice.stop,
          icon: const Icon(Icons.stop),
          label: const Text('Stop speech'),
        ),
      ],
    );
  }
}
