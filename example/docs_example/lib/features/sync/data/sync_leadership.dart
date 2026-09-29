/// Which of the browser's tabs that share one device's databases runs the
/// sync of a user — the lead tab — and how the others ask it to.
///
/// Two tabs of one device (`?device=Q` twice: lab experiment 18) share the
/// device's databases, and each ran an engine over them: both sent the same
/// queued change, both met its conflict, both asked, both answered — two
/// forced PUTs (QA 2026-09-28 SD-1). The browser elects one tab per device
/// and user (a Web Lock, released when the tab goes); it runs the sync's
/// automatic work and asks the conflicts. The others follow: they read the
/// shared database, send nothing themselves, and ask the lead tab to send
/// (a `BroadcastChannel`). Everywhere but the web a device has one tab: it
/// leads ([SoleSyncLeadership]).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

export 'package:docs_example/features/sync/data/sync_leadership_native.dart'
    if (dart.library.js_interop) 'sync_leadership_web.dart';

/// Whether this tab runs the sync of one user of one device, and the
/// channel between the tabs that share it.
abstract interface class SyncLeadership {
  /// Whether this tab leads now: `false` while another tab of the device
  /// holds the sync, `true` once this one does — for good, until [close].
  ValueListenable<bool> get leads;

  /// Asks the lead tab to run [what] — a button pressed in a tab that
  /// follows ("Send now"), or "push": a change made here waits to be sent.
  void ask(String what);

  /// What the tabs that follow asked this one to run, while it leads.
  Stream<String> get asked;

  /// Tells the tabs that follow [news], while this one leads — how its sync
  /// stands, for their panels (`LeadNews`).
  void tell(String news);

  /// What the lead tab told, while this one follows.
  Stream<String> get told;

  /// Lets go of the lead, and of the channel.
  Future<void> close();
}

/// The one tab of a device: native apps, tests — it leads, and nobody asks.
final class SoleSyncLeadership implements SyncLeadership {
  @override
  final ValueListenable<bool> leads = ValueNotifier(true);

  @override
  void ask(String what) {}

  @override
  Stream<String> get asked => const Stream.empty();

  @override
  void tell(String news) {}

  @override
  Stream<String> get told => const Stream.empty();

  @override
  Future<void> close() async {}
}
