import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/model/user_names.dart';
import 'package:docs_example/features/session/views/another_user_sheet_view.dart';
import 'package:docs_example/features/session/views/forget_user_dialog_view.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

enum _Choice { another, signOut, forget }

/// The signed-in user in the app bar — their name, or on a phone their
/// icon — and the way to somebody else.
///
/// Offers the other users by name (the demo users and whoever signed in on
/// this device before), "Another user…" — a sheet — and "Forget … on this
/// device" — a confirm dialog — each a route with a URL of its own, pushed
/// over the screen on view (ire's sheets and dialogs as routes), and "Sign
/// out".
final class const UserMenu({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      BlocSignalBuilder<SessionCubit, SessionState>(
        bloc: DI.session,
        builder: (context, state) {
          final userId = state.userId;
          if (userId == null) return const SizedBox.shrink();
          final others = [
            for (final user in {...state.knownUsers, ...demoUsers})
              if (user != userId) user,
          ];
          // A phone's masthead has room for the user's icon, not their name.
          final compact = AppWindowSize.of(context) == AppWindowSize.compact;
          return PopupMenuButton<Object>(
            tooltip: 'Signed in as $userId',
            icon: compact ? const Icon(LucideIcons.userRound) : null,
            onSelected: (choice) => unawaited(_choose(choice)),
            itemBuilder: (context) => [
              PopupMenuItem<Object>(
                enabled: false,
                child: Text('Signed in as $userId'),
              ),
              const PopupMenuDivider(),
              for (final user in others)
                PopupMenuItem<Object>(
                  key: ValueKey(user),
                  value: user,
                  child: Text('Switch to $user'),
                ),
              const PopupMenuItem<Object>(
                value: _Choice.another,
                child: Text('Another user…'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<Object>(
                value: _Choice.signOut,
                child: Text('Sign out'),
              ),
              PopupMenuItem<Object>(
                value: _Choice.forget,
                child: Text('Forget $userId on this device'),
              ),
            ],
            child: compact
                ? null
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppTokens.spaceSm,
                    ),
                    child: Chip(
                      avatar: const Icon(LucideIcons.userRound),
                      label: Text(userId),
                    ),
                  ),
          );
        },
      );

  /// What a choice does. The sheet and the dialog do their work themselves
  /// and pop what they did — the name signed in, whether the user was
  /// forgotten — for a caller that wants to go on from there.
  static Future<void> _choose(Object choice) async {
    final coordinator = DI.coordinator;
    final sessions = DI.session;
    switch (choice) {
      case final String user:
        await sessions.signIn(user);
      case _Choice.another:
        await coordinator.push(AnotherUserSheetRoute());
      case _Choice.signOut:
        await sessions.signOut();
      case _Choice.forget:
        final userId = sessions.value.userId;
        if (userId == null) return;
        await coordinator.push(ForgetUserDialogRoute(userId: userId));
    }
  }
}
