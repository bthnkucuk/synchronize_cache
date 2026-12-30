import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/session/views/user_sheet_view.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

/// The signed-in user in the demo window's title bar — their name, or in a
/// narrow window their icon — which opens the window's users: the design's
/// adaptive menu ([AppMenu]). Next to the pill on a tablet or a desktop —
/// the user marked, the other users to switch to, "Another user…", "Sign
/// out", "Forget …" ([UserSheetRoute.menu]) — and on a phone the same
/// entries as the user sheet, a route ([UserSheetRoute], `/app/user`).
///
/// A tap opens it, on its first item; so do Enter and Space, ↓, a
/// right-click and a long-press. ↑/↓ move, Enter picks, Esc closes, and the
/// focus is back on the pill once it has closed. The menu itself has no
/// URL: what its rows open — the sheet that asks for any name, the dialog
/// that forgets — are routes, as they always were.
///
/// To a screen reader it is a button, "Signed in as …". Not what the chip
/// says of itself: on the web a chip is announced as a checkbox (Flutter's
/// chips say `checked` there instead of `selected`), and its tooltip and
/// its label were read one after the other (QA 2026-09-28 #8). The chip's
/// focus is told on the pill's node, from a focus node of the pill's own
/// the chip uses: with the chip's node left out, the pill was a Tab stop of
/// Flutter's with no element the browser's focus could be on (QA round 5,
/// N35).
final class UserPill extends StatefulWidget {
  const new({super.key, required this.userId});

  final String userId;

  @override
  State<UserPill> createState() => _UserPillState();
}

class _UserPillState extends State<UserPill> {
  /// The chip's, or the narrow window's icon button's.
  final FocusNode _focus = FocusNode(debugLabel: 'UserPill');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final userId = widget.userId;
    final window = DeviceScope.of(context);
    final tooltip = 'Signed in as $userId';
    // A narrow window's title bar has room for the user's icon, not their
    // name.
    final compact =
        (AppWindow.sizeOf(context) ?? AppWindowSize.of(context)) ==
        AppWindowSize.compact;
    return AppMenu(
      semanticLabel: 'Users on ${window.device.label}',
      entries: () => UserSheetRoute.menu(DI.coordinator, window),
      onSheet: () => unawaited(UserSheetRoute.open(DI.coordinator)),
      // One node for a screen reader, the pill's words; the name in a
      // tooltip under a mouse — on a touch screen a long-press is the
      // menu's, not the tooltip's.
      builder: (context, toggle) => ListenableBuilder(
        listenable: _focus,
        builder: (context, pill) => Semantics(
          container: true,
          button: true,
          label: tooltip,
          onTap: toggle,
          focusable: _focus.canRequestFocus,
          focused: _focus.hasPrimaryFocus,
          onFocus: _focus.requestFocus,
          excludeSemantics: true,
          child: pill,
        ),
        child: AppTooltip(
          message: tooltip,
          triggerMode: TooltipTriggerMode.manual,
          excludeFromSemantics: true,
          child: compact
              ? IconButton(
                  focusNode: _focus,
                  icon: const Icon(LucideIcons.userRound),
                  onPressed: toggle,
                )
              : ActionChip(
                  focusNode: _focus,
                  avatar: const Icon(LucideIcons.userRound),
                  label: Text(userId),
                  onPressed: toggle,
                ),
        ),
      ),
    );
  }
}
