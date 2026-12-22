import 'package:material_ui/material_ui.dart';

/// Displays an AI response, OCR text, or error message in a styled card.
/// [type] is one of: 'describe', 'ask', 'read', 'error'.
class ResultCard extends StatelessWidget {
  final String text;
  final String type;

  const ResultCard({super.key, required this.text, required this.type});

  @override
  Widget build(BuildContext context) {
    final isError = type == 'error';
    final color = isError
        ? Theme.of(context).colorScheme.error.withValues(alpha: 0.15)
        : Theme.of(context).colorScheme.primary.withValues(alpha: 0.1);
    final borderColor = isError
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    final icon = isError ? Icons.error_outline : Icons.check_circle_outline;

    return Semantics(
      label: isError ? 'Error: $text' : 'Result: $text',
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: borderColor, width: 1.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: borderColor, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: SelectableText(
                text,
                style: const TextStyle(fontSize: 17, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
