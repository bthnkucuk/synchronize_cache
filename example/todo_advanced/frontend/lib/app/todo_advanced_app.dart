import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../session/session_controller.dart';
import '../ui/screens/home_screen.dart';
import '../ui/screens/sign_in_screen.dart';
import 'session_scope.dart';

/// The app: the signed-in user's screens, or the sign-in screen while
/// nobody is.
///
/// A new session gets a new [MaterialApp] under a new [SessionScope], so a
/// switch of user leaves nothing behind — no route, no dialog, no list
/// still showing the other user's rows.
class TodoAdvancedApp extends StatelessWidget {
  const TodoAdvancedApp({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<SessionController>();
    final session = controller.session;

    if (session == null) {
      return MaterialApp(
        title: 'Todo Advanced',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const SignInScreen(),
      );
    }

    return SessionScope(
      key: ObjectKey(session),
      session: session,
      child: MaterialApp(
        title: 'Todo Advanced',
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        home: const HomeScreen(),
      ),
    );
  }

  static ThemeData _theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.deepPurple,
      brightness: brightness,
    ),
  );
}
