import 'package:flutter/material.dart';

/// One experiment in the Search lab: what it is, why it is worth doing, and
/// the buttons that do it.
class LabCard extends StatelessWidget {
  const LabCard({
    required this.title,
    required this.explanation,
    required this.children,
    super.key,
  });

  final String title;

  /// What the buttons below do, and what to watch while they do it.
  final String explanation;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(explanation, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: children),
          ],
        ),
      ),
    );
  }
}
