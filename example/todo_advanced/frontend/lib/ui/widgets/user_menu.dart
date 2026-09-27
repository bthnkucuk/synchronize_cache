import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../auth/user_names.dart';
import '../../services/sync_service.dart';
import '../../session/session.dart';
import '../../session/session_controller.dart';

enum _Choice { another, signOut, forget }

/// The signed-in user in the app bar, and the way to somebody else.
///
/// Offers the other users by name (the three demo users and whoever signed
/// in on this device before — the login takes any name, under "Another
/// user…"), "Sign out", and "Forget … on this device", which deletes that
/// user's database here.
class UserMenu extends StatelessWidget {
  const UserMenu({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.read<Session>();
    final controller = context.read<SessionController>();
    final others = [
      for (final user in {...controller.knownUsers, ...demoUsers})
        if (user != session.userId) user,
    ];

    return PopupMenuButton<Object>(
      tooltip: 'Signed in as ${session.userId}',
      onSelected: (choice) => _choose(context, choice),
      itemBuilder: (context) => [
        PopupMenuItem<Object>(
          enabled: false,
          child: Text('Signed in as ${session.userId}'),
        ),
        const PopupMenuDivider(),
        for (final user in others)
          PopupMenuItem<Object>(value: user, child: Text('Switch to $user')),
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
          child: Text('Forget ${session.userId} on this device'),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Chip(
          avatar: const Icon(Icons.person_outline, size: 18),
          label: Text(session.userId),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
        ),
      ),
    );
  }

  Future<void> _choose(BuildContext context, Object choice) async {
    final controller = context.read<SessionController>();
    switch (choice) {
      case final String user:
        await controller.signIn(user);
      case _Choice.another:
        final name = await showDialog<String>(
          context: context,
          builder: (_) => const _AnotherUserDialog(),
        );
        if (name != null) await controller.signIn(name);
      case _Choice.signOut:
        await controller.signOut();
      case _Choice.forget:
        await _forget(context, controller);
    }
  }

  Future<void> _forget(
    BuildContext context,
    SessionController controller,
  ) async {
    final session = context.read<Session>();
    final unsent = context.read<SyncService>().pendingCount;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Forget ${session.userId} on this device?'),
        content: Text(
          'Their database on this device is deleted. What reached the '
          'server comes back at their next sign-in'
          '${unsent == 0 ? '.' : '; the $unsent change(s) that were never '
                    'sent are lost.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirmed == true) await controller.forget(session.userId);
  }
}

class _AnotherUserDialog extends StatefulWidget {
  const _AnotherUserDialog();

  @override
  State<_AnotherUserDialog> createState() => _AnotherUserDialogState();
}

class _AnotherUserDialogState extends State<_AnotherUserDialog> {
  final _name = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (normalizeUserName(_name.text) == null) {
      setState(() => _problem = 'A user name is $userNameRule.');
      return;
    }
    Navigator.pop(context, _name.text);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Sign in as'),
    content: TextField(
      controller: _name,
      autofocus: true,
      decoration: InputDecoration(labelText: 'Name', errorText: _problem),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Sign in')),
    ],
  );
}
