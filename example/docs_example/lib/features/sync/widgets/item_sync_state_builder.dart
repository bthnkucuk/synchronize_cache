import 'package:bloc_signals_flutter/bloc_signals_flutter.dart';
import 'package:docs_example/features/sync/cubit/item_sync_state_store.dart';
import 'package:docs_example/features/sync/model/item_sync_state.dart';
import 'package:flutter/widgets.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// Where one item stands, for as long as somebody shows it: tells the
/// session's [ItemSyncStateStore] that the item is on screen when it is
/// made, follows the store's state for it, and lets go when it is closed.
///
/// The store only reads the outbox rows of the items somebody shows, so
/// every widget that shows an item's state goes through one of these — the
/// chip on a row, the sheet it opens. A row that scrolls out of a lazily
/// built list is disposed, its cubit closed, and its item no longer read.
final class ItemSyncStateCubit extends CubitSignal<ItemSyncState> {
  new(ItemSyncStateStore store, {required String kind, required String id})
    : super(
        initialState: store.stateFor(kind, id),
        options: const SignalOptions(name: 'ItemSyncStateCubit'),
      ) {
    _untrack = store.track((kind, id));
    _stopFollowing = store.state.subscribe((_) {
      if (!isClosed) emit(store.stateFor(kind, id));
    });
  }

  late final VoidCallback _untrack;
  late final void Function() _stopFollowing;

  @override
  Future<void> close() async {
    if (isClosed) return;
    _stopFollowing();
    _untrack();
    await super.close();
  }
}

/// Builds with the sync state of one item — `todos` or `notes` [kind], and
/// [id] — and keeps it tracked while it is on screen
/// ([ItemSyncStateCubit]).
final class ItemSyncStateBuilder extends StatelessWidget {
  const new({
    super.key,
    required this.store,
    required this.kind,
    required this.id,
    required this.builder,
  });

  final ItemSyncStateStore store;
  final String kind;
  final String id;

  /// Called with the item's state, again whenever it changes.
  final Widget Function(BuildContext context, ItemSyncState state) builder;

  @override
  Widget build(BuildContext context) => BlocSignalProvider<ItemSyncStateCubit>(
    key: ValueKey((kind, id)),
    create: (_) => ItemSyncStateCubit(store, kind: kind, id: id),
    child: BlocSignalBuilder<ItemSyncStateCubit, ItemSyncState>(
      builder: builder,
    ),
  );
}
