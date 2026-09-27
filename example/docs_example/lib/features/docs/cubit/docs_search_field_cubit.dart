import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/features/docs/model/docs_search_query.dart';
import 'package:docs_example/features/docs/views/docs_search_view.dart';
import 'package:flutter/widgets.dart';
import 'package:zenrouter/zenrouter.dart';

/// The docs' search field — the sidebar's, or the search page's where there
/// is no sidebar: its text follows the search on screen, and typing edits
/// that search in place or opens one.
///
/// The field's controller lives here, owned by the docs' layout through a
/// `BlocSignalProvider` that closes it with the layout: the views stay
/// stateless (ire keeps such state in signals made in `build`; a provider
/// is the bloc_signals way). Its state is the text the field shows.
final class DocsSearchFieldCubit extends CubitSignal<String> {
  new(this._docsPath) : super(initialState: '') {
    _docsPath.addListener(_followRoute);
    _followRoute();
  }

  final StackPath<AppRoute> _docsPath;

  /// The field's controller.
  final controller = TextEditingController();

  DocsSearchRoute? _route;

  /// Follows the search route's query while the search page is the one on
  /// screen.
  void _followRoute() {
    final active = _docsPath.activeRoute;
    final route = active is DocsSearchRoute ? active : null;
    if (!identical(route, _route)) {
      _route?.queryNotifier.removeListener(_showQuery);
      _route = route;
      route?.queryNotifier.addListener(_showQuery);
    }
    _showQuery();
  }

  /// The field shows the search that is on screen, and is empty elsewhere.
  void _showQuery() {
    if (isClosed) return;
    final text = _route?.search.text ?? '';
    emit(text);
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// What typing does: changes the search on screen in place — the URL
  /// follows, the history does not grow — or opens the search page with
  /// what was typed.
  void typed(AppCoordinator coordinator, String text) {
    final route = _route;
    if (route != null) {
      route.setSearch(coordinator, route.search.copyWith(text: text));
    } else if (text.trim().isNotEmpty) {
      unawaited(
        coordinator.navigate(
          DocsSearchRoute.withSearch(DocsSearchQuery(text: text)),
        ),
      );
    }
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _docsPath.removeListener(_followRoute);
    _route?.queryNotifier.removeListener(_showQuery);
    controller.dispose();
    await super.close();
  }
}
