import 'package:bloc_signals/bloc_signals.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// How the demo's window is shown: maximized over the whole page or not,
/// and the reader's choice for its sidebar.
@immutable
final class DemoWindowState {
  const new({this.maximized = false, this.sidebarCollapsed});

  /// Whether the window fills the viewport: the site's masthead and its
  /// navigation make room for it.
  final bool maximized;

  /// Whether the reader folded the sidebar into its rail — or opened it —
  /// with the button at its foot; `null` until they did, and then the
  /// window's width decides.
  final bool? sidebarCollapsed;

  @override
  bool operator ==(Object other) =>
      other is DemoWindowState &&
      other.maximized == maximized &&
      other.sidebarCollapsed == sidebarCollapsed;

  @override
  int get hashCode => Object.hash(maximized, sidebarCollapsed);

  @override
  String toString() =>
      'DemoWindowState(${maximized ? 'maximized' : 'in the page'}'
      '${sidebarCollapsed == null ? '' : ', sidebar '
                '${sidebarCollapsed! ? 'folded' : 'open'}'})';
}

/// The demo window's own state, which outlives its screens: the site's
/// frame reads [DemoWindowState.maximized] to step aside, the window its
/// sidebar's state. Kept for as long as the app runs, whoever is signed in.
final class DemoWindowCubit extends CubitSignal<DemoWindowState> {
  new()
    : super(
        initialState: const DemoWindowState(),
        options: const SignalOptions(name: 'DemoWindowCubit'),
      );

  /// Maximizes the window, or puts it back in the page.
  void setMaximized(bool maximized) => emit(
    DemoWindowState(
      maximized: maximized,
      sidebarCollapsed: value.sidebarCollapsed,
    ),
  );

  /// The reader folded the sidebar into its rail, or opened it.
  void setSidebarCollapsed(bool collapsed) => emit(
    DemoWindowState(maximized: value.maximized, sidebarCollapsed: collapsed),
  );
}
