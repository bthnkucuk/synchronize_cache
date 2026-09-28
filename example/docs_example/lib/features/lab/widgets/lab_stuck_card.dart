import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/core/message/message_toast.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/lab/cubit/lab_stuck_cubit.dart';
import 'package:docs_example/features/lab/widgets/lab_card.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:flutter/material.dart';

/// The documents the engine has given up on, with the two things to do
/// about them. Two ways to get one here: an attachment that answers 403 (a
/// reason the row is to blame for), or any failure repeated past
/// `SearchConfig.maxTryCount`.
final class LabStuckCard extends StatelessWidget {
  const new({super.key, required this.search});

  final AppSearch search;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<LabStuckCubit>(
    create: (_) => LabStuckCubit(search),
    child: BlocSignalConsumer<LabStuckCubit, LabStuckState>(
      listenWhen: (previous, current) =>
          current.message != null && current.message != previous.message,
      listener: (context, state) {
        state.message?.showToast(context);
        context.read<LabStuckCubit>().clearMessage();
      },
      builder: (context, state) {
        final cubit = context.read<LabStuckCubit>();
        final stuck = state.stuck;
        final none = stuck?.isEmpty ?? true;
        return LabCard(
          title: 'Documents the engine gave up on',
          explanation:
              'A document is stuck once it has failed SearchConfig.maxTryCount '
              'times for a reason of its own — a 403 on its attachment, a '
              'row the app cannot read. Nothing retries it until you do, or '
              'until the row changes.',
          children: [
            OutlinedButton(
              onPressed: state.busy ? null : () => unawaited(cubit.look()),
              child: const Text('Look'),
            ),
            FilledButton.tonal(
              onPressed: state.busy || none
                  ? null
                  : () => unawaited(cubit.retry()),
              child: const Text('Retry them'),
            ),
            OutlinedButton(
              onPressed: state.busy || none
                  ? null
                  : () => unawaited(cubit.drop()),
              child: const Text('Give up on them'),
            ),
            if (stuck != null)
              SizedBox(
                width: double.infinity,
                child: Text(
                  stuck.isEmpty
                      ? 'Nothing is stuck.'
                      : [
                          for (final document in stuck)
                            '${document.kind}/${document.id} — '
                                '${document.tryCount} tries, '
                                '${document.lastError ?? 'no message'}',
                        ].join('\n'),
                  style: AppTypography.of(context).data,
                ),
              ),
          ],
        );
      },
    ),
  );
}
