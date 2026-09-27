import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/item_sync_state.dart';
import '../../services/item_sync_state_store.dart';
import '../../services/sync_service.dart';

/// Builds with the sync state of one item, and tells the store that the item
/// is on screen for as long as this widget is.
///
/// The store only reads the outbox rows of items somebody shows, so every
/// widget that shows an item's state goes through this: the chip on a card,
/// the sheet it opens. A card that scrolls out of a lazily built list is
/// disposed, and its item stops being read.
class ItemSyncStateBuilder extends StatefulWidget {
  const ItemSyncStateBuilder({
    super.key,
    required this.kind,
    required this.id,
    required this.builder,
  });

  /// `todos` or `notes`.
  final String kind;
  final String id;

  /// Called with the item's current state, again whenever it changes.
  final Widget Function(BuildContext context, ItemSyncState state) builder;

  @override
  State<ItemSyncStateBuilder> createState() => _ItemSyncStateBuilderState();
}

class _ItemSyncStateBuilderState extends State<ItemSyncStateBuilder> {
  late final ItemSyncStateStore _store;
  late VoidCallback _untrack;

  @override
  void initState() {
    super.initState();
    _store = context.read<SyncService>().itemStates;
    _untrack = _store.track((widget.kind, widget.id));
  }

  @override
  void didUpdateWidget(ItemSyncStateBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind || oldWidget.id != widget.id) {
      _untrack();
      _untrack = _store.track((widget.kind, widget.id));
    }
  }

  @override
  void dispose() {
    _untrack();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) =>
        widget.builder(context, _store.stateFor(widget.kind, widget.id)),
  );
}
