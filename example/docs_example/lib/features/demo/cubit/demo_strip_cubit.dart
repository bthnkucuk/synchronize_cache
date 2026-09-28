import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/config/router/app_route.dart';
import 'package:docs_example/config/router/tabs_path.dart';
import 'package:docs_example/design/design.dart';
import 'package:docs_example/features/demo/cubit/demo_drafts.dart';
import 'package:docs_example/features/demo/model/demo_section.dart';
import 'package:docs_example/features/demo/views/demo_tabs_view.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the window's tab strip and navigation show: the open tabs, the
/// active one, and the section it belongs to.
@immutable
final class DemoStripState {
  const new({
    required this.tabs,
    required this.activeId,
    required this.section,
  });

  final List<AppTab> tabs;

  /// The id of the tab on screen — its URL's path.
  final String activeId;

  /// The section of the tab on screen: what the sidebar selects.
  final DemoSection section;

  @override
  bool operator ==(Object other) =>
      other is DemoStripState &&
      listEquals(other.tabs, tabs) &&
      other.activeId == activeId &&
      other.section == section;

  @override
  int get hashCode => Object.hash(Object.hashAll(tabs), activeId, section);

  @override
  String toString() => 'DemoStripState($activeId, ${tabs.length} tabs)';
}

/// The tab strip of the demo's window, read off its [TabsPath]: a pinned
/// tab per section, then the opened items under their titles as they
/// change — a todo renamed on another device is renamed in its tab — each
/// marked while it holds unsaved edits ([DemoDrafts]).
///
/// It only reads: the path is the one list of tabs, the router's. Opening,
/// activating and closing go through the coordinator (`DemoTabs`).
final class DemoStripCubit extends CubitSignal<DemoStripState> {
  new({required this._path, required this._session, required this._drafts})
    : super(
        initialState: _derive(_path, const {}, const {}),
        options: const SignalOptions(name: 'DemoStripCubit'),
      ) {
    _path.addListener(_follow);
    _stopDrafts = _drafts.state.subscribe((_) => _deriveAndEmit());
    _follow();
  }

  final TabsPath<AppRoute> _path;
  final Session _session;
  final DemoDrafts _drafts;
  late final void Function() _stopDrafts;

  /// The titles of the opened items, by tab id, as last read.
  final Map<String, String> _labels = {};
  final Map<String, StreamSubscription<String?>> _watches = {};

  /// Follows the path: a title watch for every opened item, none for a
  /// closed one.
  void _follow() {
    if (isClosed) return;
    final open = {
      for (final tab in _path.opened.whereType<DemoItemTab>()) tab.tabId: tab,
    };
    for (final id in [..._watches.keys]) {
      if (open.containsKey(id)) continue;
      unawaited(_watches.remove(id)!.cancel());
      _labels.remove(id);
    }
    for (final MapEntry(key: id, value: tab) in open.entries) {
      _watches.putIfAbsent(
        id,
        () => tab.watchLabel(_session).listen((label) {
          if (label == null || label.isEmpty) {
            _labels.remove(id);
          } else {
            _labels[id] = label;
          }
          _deriveAndEmit();
        }),
      );
    }
    _deriveAndEmit();
  }

  void _deriveAndEmit() {
    if (isClosed) return;
    emit(_derive(_path, _labels, _drafts.value));
  }

  static DemoStripState _derive(
    TabsPath<AppRoute> path,
    Map<String, String> labels,
    Map<String, DemoDraft> drafts,
  ) {
    final tabs = path.stack;
    final active = path.activeRoute as DemoTab;
    return DemoStripState(
      tabs: [
        for (final (index, route) in tabs.indexed)
          if (route case final DemoTab tab)
            index < path.pinnedCount
                ? AppTab(
                    id: tab.tabId,
                    label: tab.section.label,
                    icon: tab.section.icon,
                    pinned: true,
                  )
                : _itemTab(tab as DemoItemTab, labels, drafts),
      ],
      activeId: active.tabId,
      section: active.section,
    );
  }

  static AppTab _itemTab(
    DemoItemTab tab,
    Map<String, String> labels,
    Map<String, DemoDraft> drafts,
  ) {
    final draft = drafts[tab.tabId];
    return AppTab(
      id: tab.tabId,
      label: draft?.label ?? labels[tab.tabId] ?? tab.tabLabel,
      icon: tab.tabIcon,
      dirty: draft != null,
    );
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    _path.removeListener(_follow);
    _stopDrafts();
    for (final watch in _watches.values) {
      unawaited(watch.cancel());
    }
    _watches.clear();
    await super.close();
  }
}
