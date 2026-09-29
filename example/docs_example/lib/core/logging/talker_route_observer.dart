import 'package:docs_example/core/logging/logging.dart';
import 'package:flutter/widgets.dart';

/// Writes a sheet or a dialog — a page with a name — opening and closing:
/// ire's `TalkerRouterObserverX`, the one navigator observer of the
/// coordinator.
///
/// Screens are logged by their URL instead: each navigation the coordinator
/// commits is written ([logNavigations]), which is what a website's log
/// wants to say and what a navigator cannot see — a page of zenrouter's
/// default transitions has no name.
final class TalkerRouterObserverX extends NavigatorObserver {
  new({required this.talker});

  final Talker talker;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (route.settings.name case final name?) {
      writeLog(talker, LogTopic.route, 'Open route named $name');
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (route.settings.name case final name?) {
      writeLog(talker, LogTopic.route, 'Close route named $name');
    }
  }
}
