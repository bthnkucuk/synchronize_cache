import 'dart:async';

import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/core/lost_focus_keys.dart';
import 'package:docs_example/features/search/views/search_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The site's search from the keyboard, wherever the focus is: ⌘K (Ctrl+K
/// off Apple's systems) opens the search palette and closes it again, and
/// `/` opens it — unless the key is being typed into a text field, which
/// keeps it. A page with a search field of its own ([PageSearchField])
/// takes `/` for that field instead.
///
/// It sits over the whole app, as the devtools' shortcut does: the keys
/// come up to here through every focused widget — and while no widget has
/// the focus, they are heard all the same ([LostFocusKeys]).
final class SearchShortcuts extends StatelessWidget {
  const new({super.key, required this.coordinator, required this.child});

  /// ⌘K and Ctrl+K: open or close the palette.
  static const toggleKeys = [
    SingleActivator(LogicalKeyboardKey.keyK, meta: true),
    SingleActivator(LogicalKeyboardKey.keyK, control: true),
  ];

  /// `/`, whichever key types it on the reader's keyboard.
  static const slash = CharacterActivator('/');

  final AppCoordinator coordinator;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final toggle = _ToggleSearchAction(coordinator);
    final open = _OpenSearchAction(coordinator);
    // While the focus is nowhere — the page lost the browser's focus — the
    // same keys, heard without it.
    return LostFocusKeys(
      bindings: {
        for (final key in toggleKeys)
          key: () => toggle.invoke(const ToggleSearchIntent()),
        slash: () {
          if (open.isEnabled(const OpenSearchIntent())) {
            open.invoke(const OpenSearchIntent());
          }
        },
      },
      child: Shortcuts(
        shortcuts: {
          for (final key in toggleKeys) key: const ToggleSearchIntent(),
          slash: const OpenSearchIntent(),
        },
        child: Actions(
          actions: {ToggleSearchIntent: toggle, OpenSearchIntent: open},
          child: child,
        ),
      ),
    );
  }
}

/// A route whose page has a search field of its own — the log: `/`
/// focuses that field while the route is on screen, instead of opening the
/// site's search. ⌘K is the site's search on every page.
mixin PageSearchField {
  /// Gives the page's search field the focus.
  void focusSearch();
}

/// What ⌘K asks for.
final class const ToggleSearchIntent() extends Intent {}

/// What `/` asks for.
final class const OpenSearchIntent() extends Intent {}

/// Whether the search palette is on screen.
bool _open(AppCoordinator coordinator) =>
    coordinator.root.activeRoute is SearchRoute;

final class _ToggleSearchAction extends Action<ToggleSearchIntent> {
  new(this.coordinator);

  final AppCoordinator coordinator;

  @override
  Object? invoke(ToggleSearchIntent intent) {
    unawaited(
      _open(coordinator)
          ? coordinator.pop()
          : coordinator.pushOrMoveToTop(SearchRoute.reopen()),
    );
    return null;
  }
}

final class _OpenSearchAction extends Action<OpenSearchIntent> {
  new(this.coordinator);

  final AppCoordinator coordinator;

  /// Off while a text field has the focus — the `/` is typed into it — and
  /// while the palette is open, which handles its own keys.
  @override
  bool isEnabled(OpenSearchIntent intent) {
    if (_open(coordinator)) return false;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused == null) return true;
    return focused.widget is! EditableText &&
        focused.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  @override
  Object? invoke(OpenSearchIntent intent) {
    if (coordinator.activePath.activeRoute case final PageSearchField page) {
      page.focusSearch();
      return null;
    }
    unawaited(coordinator.pushOrMoveToTop(SearchRoute.reopen()));
    return null;
  }
}
