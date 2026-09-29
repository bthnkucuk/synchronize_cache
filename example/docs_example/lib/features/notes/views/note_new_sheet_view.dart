import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/config/router/module.dart';
import 'package:docs_example/config/router/rules/sign_in_required_rule.dart';
import 'package:docs_example/config/router/stacked_route.dart';
import 'package:docs_example/features/demo/device_scope.dart';
import 'package:docs_example/features/demo/views/demo_view.dart';
import 'package:docs_example/features/notes/cubit/note_form_cubit.dart';
import 'package:docs_example/features/notes/views/notes_view.dart';
import 'package:docs_example/features/notes/widgets/note_form.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:flutter/widgets.dart';

/// `/app/notes/new`: a new note — a sheet over the demo's window.
final class NoteNewSheetRoute extends AppRoute
    with RequiresSignIn, StackedRoute, RouteSheet {
  @override
  String get sheetName => 'NoteNewSheet';

  /// Opened by its URL, over the note list.
  @override
  AppRoute get parent => NotesTab();

  /// Over the window, on the demo's stack.
  @override
  Type? get layout => DemoLayout;

  @override
  Uri toUri() => appLocation(DemoRouteId.noteNew);

  @override
  Widget build(covariant AppCoordinator coordinator, BuildContext context) {
    final session = DeviceScope.of(context).session.value.session;
    if (session == null) return const SizedBox.shrink();
    return BlocSignalProvider<NoteFormCubit>(
      create: (_) => NoteFormCubit(notes: session.notes),
      child: const NoteFormSheet(),
    );
  }
}
