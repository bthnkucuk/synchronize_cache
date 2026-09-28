import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:zenrouter/zenrouter.dart';

/// `?run=` on a page of the lab: the scenarios to run as it opens — `all`,
/// or ids with commas between them (`run=K1-3,P3`) — for a link that runs
/// them, and for an agent that reads the outcomes from the log instead of
/// the screen. Arriving while the page is open, it runs them there.
///
/// The run once started, the URL says it no more ([runTaken]): a refresh
/// shows the page, it does not run everything again.
mixin RunQuery on AppRoute, RouteQueryParameters {
  /// What `?run=` asks for; `null` for nothing.
  String? get run => queries['run'];

  /// The page's URL with its `?run=`, the ids in it written with bare
  /// commas (`run=K1-3,P3`), as the search tab writes its lists.
  Uri locationWithRun(RouteId id) {
    final uri = appLocation(id, query: queries);
    return uri.hasQuery
        ? uri.replace(query: uri.query.replaceAll('%2C', ','))
        : uri;
  }

  /// The run has started: `run` leaves the URL — in place, without a
  /// history entry, when this page is the one on screen.
  void runTaken(Coordinator coordinator) {
    if (!queries.containsKey('run')) return;
    final next = {...queries}..remove('run');
    if (identical(coordinator.activePath.activeRoute, this)) {
      updateQueries(coordinator, queries: next);
    } else {
      queries = next;
    }
  }
}
