import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/widgets/user_menu.dart';
import 'package:docs_example/features/sync/widgets/sync_status_pill.dart';
import 'package:flutter/material.dart';

/// The demo's part of the site's masthead: the sync status and the
/// signed-in user — two actions, what a phone's masthead holds. Nothing
/// while nobody is signed in.
final class const DemoMastheadActions({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SessionCubit, SessionState>(
        bloc: DI.session,
        buildWhen: (previous, current) =>
            !identical(previous.session, current.session),
        builder: (context, state) {
          final session = state.session;
          if (session == null) return const SizedBox.shrink();
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SyncStatusPill(session: session),
              const UserMenu(),
            ],
          );
        },
      );
}
