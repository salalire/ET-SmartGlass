import 'package:material_ui/material_ui.dart';

/// Displays an AI response, OCR text, or error message in a styled card.
/// [type] is one of: 'describe', 'ask', 'read', 'error'.
class ResultCard extends StatelessWidget {
  final String text;
  final String type;

  const ResultCard({super.key, required this.text, required this.type});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final isError = type == 'error';

    final Color accentColor = isError
        ? colors.error
        : type == 'describe'
            ? const Color(0xFF1565C0)
            : type == 'ask'
                ? const Color(0xFF00897B)
                : const Color(0xFF6A1B9A);

    final IconData icon = isError
        ? Icons.error_outline
        : type == 'describe'
            ? Icons.visibility
            : type == 'ask'
                ? Icons.question_answer
                : Icons.text_fields;

    final String label = isError ? 'Error' : 'Result';

    return Semantics(
      label: '$label: $text',
      child: Container(
        decoration: BoxDecoration(
          color: accentColor.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: accentColor.withValues(alpha: 0.4),
            width: 1.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header bar
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.15),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(14),
                  topRight: Radius.circular(14),
                ),
              ),
              child: Row(
                children: [
                  Icon(icon, color: accentColor, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: accentColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            // Content
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                text,
                style: theme.textTheme.bodyLarge?.copyWith(
                  height: 1.6,
                  color: colors.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
