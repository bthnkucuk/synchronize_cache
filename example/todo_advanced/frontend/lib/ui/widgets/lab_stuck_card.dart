import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:search_engine/search_engine.dart';

import '../../search/app_search.dart';
import 'lab_card.dart';

/// The documents the engine has given up on, with the two things you can do
/// about them.
///
/// Same vocabulary as the sync panel's stuck operations, and for the same
/// reason: something that keeps failing must be visible and must be either
/// retryable or discardable by hand. Two ways to get one here: an attachment
/// that answers 403 (a reason the row is to blame for), or any failure
/// repeated past `SearchConfig.maxTryCount`.
class LabStuckCard extends StatefulWidget {
  const LabStuckCard({super.key});

  @override
  State<LabStuckCard> createState() => _LabStuckCardState();
}

class _LabStuckCardState extends State<LabStuckCard> {
  List<StuckDocument>? _stuck;
  bool _busy = false;

  Future<void> _load() => _run(then: 'Read the stuck list');

  Future<void> _retry() => _run(
    action: context.read<AppSearch>().retryStuck,
    then: 'Put back in the queue with a fresh budget',
  );

  Future<void> _drop() => _run(
    action: context.read<AppSearch>().dropStuck,
    then: 'Forgotten. What was already indexed is still findable',
  );

  /// Runs [action], if there is one, and always reads the list again — the
  /// point of every button here is what the list says afterwards.
  Future<void> _run({
    required String then,
    Future<void> Function()? action,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final search = context.read<AppSearch>();
    setState(() => _busy = true);
    try {
      await action?.call();
      final stuck = await search.stuckDocuments();
      if (mounted) setState(() => _stuck = stuck);
      messenger.showSnackBar(SnackBar(content: Text(then)));
    } on Object catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not do that: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stuck = _stuck;

    return LabCard(
      title: 'Documents the engine gave up on',
      explanation:
          'A document is stuck once it has failed SearchConfig.maxTryCount '
          'times for a reason of its own — a 403 on its attachment, a row '
          'the app cannot read. Nothing retries it until you do, or until '
          'the row changes.',
      children: [
        OutlinedButton(
          onPressed: _busy ? null : _load,
          child: const Text('Look'),
        ),
        FilledButton.tonal(
          onPressed: _busy || (stuck?.isEmpty ?? true) ? null : _retry,
          child: const Text('Retry them'),
        ),
        OutlinedButton(
          onPressed: _busy || (stuck?.isEmpty ?? true) ? null : _drop,
          child: const Text('Give up on them'),
        ),
        if (stuck != null)
          SizedBox(
            width: double.infinity,
            child: Text(
              stuck.isEmpty
                  ? 'Nothing is stuck.'
                  : stuck
                        .map(
                          (document) =>
                              '${document.kind}/${document.id} — '
                              '${document.tryCount} tries, '
                              '${document.lastError ?? 'no message'}',
                        )
                        .join('\n'),
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}
