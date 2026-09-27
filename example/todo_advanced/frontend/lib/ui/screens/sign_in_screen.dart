import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/device.dart';
import '../../auth/user_names.dart';
import '../../session/session_controller.dart';

/// Who is using this device?
///
/// Shown while nobody is signed in: at the first start, after a sign-out,
/// after "Forget this user". Users are names — the example has no
/// passwords — and each of them gets a database of their own on this
/// device, which is what the rest of the app is about.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _name = TextEditingController();
  String? _nameProblem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _signIn(String name) async {
    if (normalizeUserName(name) == null) {
      setState(() => _nameProblem = 'A user name is $userNameRule.');
      return;
    }
    setState(() => _nameProblem = null);
    // Any failure is kept by the controller and shown below.
    await context.read<SessionController>().signIn(name);
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SessionController>();
    final device = context.read<Device>();
    final theme = Theme.of(context);
    final opening = controller.opening;
    final busy = opening != null;
    final users = [
      ...controller.knownUsers,
      for (final user in demoUsers)
        if (!controller.knownUsers.contains(user)) user,
    ];

    return Scaffold(
      appBar: AppBar(title: Text('Todo Advanced · ${device.label}')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.all(24),
            shrinkWrap: true,
            children: [
              Text(
                'Who is using this device?',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Every user has a database of their own on this device, and '
                'sees only their own todos and notes. Users are names — '
                'there is no password in this example.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final user in users)
                    FilledButton.tonal(
                      onPressed: busy ? null : () => _signIn(user),
                      child: Text(
                        controller.knownUsers.contains(user)
                            ? '$user · data on this device'
                            : user,
                        semanticsLabel: 'Sign in as $user',
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _name,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: 'Another name',
                  helperText: 'Any name works: $userNameRule.',
                  errorText: _nameProblem,
                ),
                onSubmitted: busy ? null : _signIn,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  onPressed: busy ? null : () => _signIn(_name.text),
                  child: const Text('Sign in'),
                ),
              ),
              if (busy) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Opening $opening\'s data on this device…'),
                    ),
                  ],
                ),
              ],
              if (controller.error case final error?) ...[
                const SizedBox(height: 20),
                Text(
                  'That did not work: $error',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
