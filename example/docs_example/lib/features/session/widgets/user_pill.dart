import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// The signed-in user in the demo window's title bar — their name, or on a
/// phone their icon — which opens the user sheet ([UserSheetRoute]): the
/// way to somebody else, out, or away from this device.
///
/// To a screen reader it is a button, "Signed in as …". Not what the chip
/// says of itself: on the web a chip is announced as a checkbox (Flutter's
/// chips say `checked` there instead of `selected`), and its tooltip and
/// its label were read one after the other (QA 2026-09-28 #8).
final class UserPill extends StatelessWidget {
  const new({super.key, required this.userId});

  final String userId;

  static void _open() => unawaited(DI.coordinator.push(UserSheetRoute()));

  @override
  Widget build(BuildContext context) {
    final tooltip = 'Signed in as $userId';
    // A phone's title bar has room for the user's icon, not their name.
    final compact =
        (AppWindow.sizeOf(context) ?? AppWindowSize.of(context)) ==
        AppWindowSize.compact;
    if (compact) {
      return IconButton(
        tooltip: tooltip,
        icon: const Icon(LucideIcons.userRound),
        onPressed: _open,
      );
    }
    return Semantics(
      container: true,
      button: true,
      label: tooltip,
      onTap: _open,
      excludeSemantics: true,
      child: ActionChip(
        avatar: const Icon(LucideIcons.userRound),
        label: Text(userId),
        tooltip: tooltip,
        onPressed: _open,
      ),
    );
  }
}
