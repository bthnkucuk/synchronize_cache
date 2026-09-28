import 'dart:async';

import 'package:docs_example/config/di.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/route_seo.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/core/message/message_sink.dart';
import 'package:docs_example/design/gallery.dart';
import 'package:docs_example/features/design/views/design_discard_dialog_view.dart';
import 'package:docs_example/features/design/views/design_sheet_view.dart';
import 'package:docs_example/features/design/views/design_sort_sheet_view.dart';
import 'package:docs_example/features/home/views/landing_view.dart';
import 'package:flutter/widgets.dart';

/// `/design`: every component and token of the design system.
final class DesignRoute extends AppRoute with RouteSeo {
  @override
  Type? get layout => HomeLayout;

  @override
  Uri toUri() => appLocation(DesignRouteId.gallery);

  @override
  String get title => 'Design system';

  @override
  String get description =>
      'Hard Copy, the design system of this site: ink on paper and flat '
      'sticker colors — every token and component, in every state.';

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) =>
      const DesignView();
}

/// `/design`: the design system's gallery, in the current theme, with a
/// switch to the other one.
///
/// Its sheets and its dialog are routes of their own — `/design/sheet`,
/// `/design/sort`, `/design/discard` — pushed over the gallery, which stays
/// the page below them. The picker and the dialog pop a typed result, and
/// the gallery says what came back.
final class const DesignView({super.key}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => DesignGallery(
    onOpenSheet: () => unawaited(DI.coordinator.push(DesignSheetRoute())),
    onOpenPicker: () => unawaited(_sort()),
    onOpenDialog: () => unawaited(_discard()),
  );

  /// The picker pops the order picked, or nothing when it was closed.
  static Future<void> _sort() async {
    final sort = await DI.coordinator.push<String>(DesignSortSheetRoute());
    if (sort == null) return;
    Message('Sorted by $sort', importance: MessageImportance.info).send();
  }

  /// The dialog pops the decision, or nothing when it was dismissed.
  static Future<void> _discard() async {
    final discard = await DI.coordinator.push<bool>(DesignDiscardDialogRoute());
    if (discard == null) return;
    (discard
            ? const Message(
                'Change discarded',
                importance: MessageImportance.warning,
              )
            : const Message(
                'Change kept in the queue',
                importance: MessageImportance.info,
              ))
        .send();
  }
}
