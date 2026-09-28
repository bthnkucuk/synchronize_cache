import 'dart:async';

import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/config/router/rules/already_signed_in_rule.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/home/views/not_found_view.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/cubit/user_name_field_cubit.dart';
import 'package:docs_example/features/session/model/user_names.dart';
import 'package:docs_example/features/todos/views/todos_view.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:super_sliver_list/super_sliver_list.dart';
import 'package:zenrouter/zenrouter.dart';

/// `/app/sign-in?next=`: who is using this device?
///
/// Somebody who is signed in already is sent on to [next] by the app-wide
/// [AlreadySignedInRule], which knows it as a [SignInPage]. `next` is a
/// query parameter, not part of the route's identity: the sign-in is one
/// screen however many guarded URLs sent a visitor to it.
final class SignInRoute extends AppRoute
    with RouteQueryParameters, SignInPage, RouteSeo {
  new({String? next})
    : queryNotifier = ValueNotifier({
        if (next != null && next.isNotEmpty) nextKey: next,
      });

  /// `?next=`: where to go once somebody is signed in.
  static const nextKey = 'next';

  @override
  final ValueNotifier<Map<String, String>> queryNotifier;

  /// Where to go once somebody is signed in.
  String? get next => query(nextKey);

  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.signIn, query: queries);

  @override
  String get title => 'Sign in · Demo';

  @override
  String get description =>
      'Who is using this device? Every user of the demo has a database of '
      'their own here and sees only their own todos and notes.';

  /// The route [next] names — or the first tab, for a `next` that is
  /// missing, unknown, or the sign-in itself.
  Future<AppRoute> destination(AppCoordinator coordinator) async {
    final next = this.next;
    final uri = next == null ? null : Uri.tryParse(next);
    if (uri == null || !uri.path.startsWith('/')) return TodosTab();
    final route = await coordinator.parseRouteFromUri(uri);
    return switch (route) {
      null || SignInRoute() || NotFoundRoute() => TodosTab(),
      final route => route,
    };
  }

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const SignInView();
}

/// `/app/sign-in`: who is using this device?
///
/// Shown while nobody is signed in — at the first start, after a sign-out,
/// after "Forget this user". Users are names; the example has no passwords.
/// Each of them gets a database of their own on this device, which is what
/// the rest of the demo is about. Once somebody is signed in, the demo's
/// view takes them where they were going.
///
/// Opening a user's data is a transient state ([AppPendingBuilder]): the
/// user picked is marked at once; a sign-in that lasts the design's delay
/// shows its progress in place — on the user's card, or in Sign in for a
/// typed name — and disables the rest, for at least the design's minimum.
/// Nothing appears under the button, nothing moves.
final class const SignInView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => BlocSignalProvider<UserNameFieldCubit>(
    create: (_) => UserNameFieldCubit(),
    child: BlocSignalBuilder<SessionCubit, SessionState>(
      bloc: DI.session,
      builder: (context, state) => AppPendingBuilder(
        pending: state.opening != null,
        builder: (context, busy) {
          final theme = Theme.of(context);
          final opening = state.opening;
          final users = [
            ...state.knownUsers,
            for (final user in demoUsers)
              if (!state.knownUsers.contains(user)) user,
          ];
          final message = state.message;
          final field = context.read<UserNameFieldCubit>();
          final rows = <Widget>[
            Wrap(
              alignment: .spaceBetween,
              crossAxisAlignment: .center,
              spacing: AppTokens.spaceMd,
              runSpacing: AppTokens.spaceSm,
              children: [
                const AppLogo(),
                AppStamp(DI.device.label, icon: LucideIcons.smartphone),
              ],
            ),
            const SizedBox(height: AppTokens.spaceLg),
            Text(
              'Who is using this device?',
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: AppTokens.spaceSm),
            Text(
              'Every user has a database of their own on this device, and '
              'sees only their own todos and notes. Users are names — there '
              'is no password in this example.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: AppTokens.spaceLg),
            for (final user in users)
              Padding(
                key: ValueKey(user),
                padding: const .only(bottom: AppTokens.spaceSm),
                child: Semantics(
                  label: 'Sign in as $user',
                  child: AppChoiceCard(
                    label: user,
                    icon: LucideIcons.userRound,
                    value: state.knownUsers.contains(user)
                        ? 'data on this device'
                        : null,
                    selected: opening == user,
                    busy: busy && opening == user,
                    onTap: busy ? null : () => unawaited(_signIn(field, user)),
                  ),
                ),
              ),
            const SizedBox(height: AppTokens.spaceMd),
            BlocSignalBuilder<UserNameFieldCubit, String?>(
              builder: (context, problem) => TextField(
                controller: field.controller,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: 'Another name',
                  helperText: 'Any name works: $userNameRule.',
                  errorText: problem,
                ),
                onSubmitted: busy
                    ? null
                    : (name) => unawaited(_signIn(field, name)),
              ),
            ),
            const SizedBox(height: AppTokens.spaceMd),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () => unawaited(_signIn(field, field.controller.text)),
                // A typed name's data opening: in the button, in place.
                child: AppButtonProgress(
                  busy: busy && opening != null && !users.contains(opening),
                  child: const Text('Sign in'),
                ),
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: AppTokens.spaceLg),
              AppCallout(
                tone: AppTone.negative,
                title: 'That did not work',
                child: Text(message.localized),
              ),
            ],
          ];
          return Align(
            alignment: .topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppTokens.readingMaxWidth,
              ),
              child: SuperListView.builder(
                padding: const .all(AppTokens.spaceLg),
                itemCount: rows.length,
                itemBuilder: (context, index) => rows[index],
              ),
            ),
          );
        },
      ),
    ),
  );

  /// Signs [name] in when the backend would take it; a failure is kept by
  /// the session and shown under the users. Nothing while a user's data
  /// opens: the screen looks busy only once that has lasted the design's
  /// delay, and a second pick meanwhile must not queue another sign-in.
  static Future<void> _signIn(UserNameFieldCubit field, String name) async {
    if (DI.session.value.opening != null) return;
    if (!field.check(name)) return;
    await DI.session.signIn(name);
  }
}
