import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/core/app_away.dart';
import 'package:docs_example/core/demo_connectivity.dart';
import 'package:docs_example/core/message/message.dart';
import 'package:docs_example/database/database.dart';
import 'package:docs_example/features/cases/data/case_repository.dart';
import 'package:docs_example/features/cases/data/case_sync.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/lab/failures/lab_message.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/tables/data/feature_sync.dart';
import 'package:flutter/foundation.dart' show immutable, listEquals;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// What the runnable cases stand on: the records of the four strategy
/// cases as this device has them, this device's clock, and what a button
/// is doing.
@immutable
final class CasesState {
  const new({
    this.tags = const [],
    this.preference,
    this.progress,
    this.counter,
    this.skew = Duration.zero,
    this.busy = false,
    this.message,
  });

  /// The tags (serverWins), by name.
  final List<Tag> tags;

  /// This device's preferences (clientWins); `null` until set up.
  final Preference? preference;

  /// The reading position (lastWriteWins); `null` until set up.
  final ReadingProgress? progress;

  /// The tally (merge); `null` until set up.
  final Counter? counter;

  /// How far this device's clock is off, for lastWriteWins.
  final Duration skew;

  /// Whether a button's work is under way.
  final bool busy;

  /// How the last button went — shown once, then cleared.
  final Message? message;

  CasesState copyWith({
    List<Tag>? tags,
    Preference? preference,
    ReadingProgress? progress,
    Counter? counter,
    Duration? skew,
    bool? busy,
  }) => CasesState(
    tags: tags ?? this.tags,
    preference: preference ?? this.preference,
    progress: progress ?? this.progress,
    counter: counter ?? this.counter,
    skew: skew ?? this.skew,
    busy: busy ?? this.busy,
    message: message,
  );

  CasesState withMessage(Message? message) => CasesState(
    tags: tags,
    preference: preference,
    progress: progress,
    counter: counter,
    skew: skew,
    busy: busy,
    message: message,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CasesState &&
          listEquals(other.tags, tags) &&
          other.preference == preference &&
          other.progress == progress &&
          other.counter == counter &&
          other.skew == skew &&
          other.busy == busy &&
          other.message == message;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(tags),
    preference,
    progress,
    counter,
    skew,
    busy,
    message,
  );
}

/// The Cases page's buttons: what this device does to its records of the
/// strategy cases ([CaseRepository]), what the Lab's other device does to
/// them on the server ([LabActions]), and the sends that make them meet —
/// each ending in a run of the sync log that tells how the strategy
/// settled it.
final class CasesCubit extends CubitSignal<CasesState> {
  new({required this._cases, required this._actions, required this._sync})
    : super(
        initialState: CasesState(skew: _cases.clockSkew),
        options: const SignalOptions(name: 'CasesCubit'),
      ) {
    _subscriptions = [
      _cases.watchTags().listen((tags) => _emit(value.copyWith(tags: tags))),
      _cases.watchPreferences().listen(
        (preference) => _emit(
          CasesState(
            tags: value.tags,
            preference: preference,
            progress: value.progress,
            counter: value.counter,
            skew: value.skew,
            busy: value.busy,
            message: value.message,
          ),
        ),
      ),
      _cases.watchProgress().listen(
        (progress) => _emit(
          CasesState(
            tags: value.tags,
            preference: value.preference,
            progress: progress,
            counter: value.counter,
            skew: value.skew,
            busy: value.busy,
            message: value.message,
          ),
        ),
      ),
      _cases.watchCounter().listen(
        (counter) => _emit(
          CasesState(
            tags: value.tags,
            preference: value.preference,
            progress: value.progress,
            counter: counter,
            skew: value.skew,
            busy: value.busy,
            message: value.message,
          ),
        ),
      ),
    ];
  }

  final CaseRepository _cases;
  final LabActions _actions;
  final SyncService _sync;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// The tags the serverWins case starts from.
  static const tagNames = ['home', 'urgent', 'work'];

  /// How many rows the paging case writes: 24 pages of the demo's 50
  /// (`SyncService.pageSize`; the engine's default is 500).
  static const manyRows = 1200;

  /// The rows a pull asks for at a time, in the demo.
  static const pageSize = SyncService.pageSize;

  /// How many changes the burst case makes at once.
  /// The fields of a tag the other device writes, besides its name: its
  /// colour, the model's default — a tag as the app writes one (QA round 4,
  /// N33).
  static const _tagFields = {'color': 'yellow'};

  static const burst = 5;

  // --- Setting up

  /// Makes every case's records here — three tags, this device's
  /// preferences, a book, a tally — and sends them, so that the other
  /// device has something to change.
  Future<void> setUp() => _act('Setting up the cases', () async {
    for (final name in tagNames) {
      if (value.tags.every((tag) => tag.id != _cases.tagId(name))) {
        await _cases.addTag(name, id: _cases.tagId(name));
      }
    }
    await _cases.ensurePreferences();
    await _cases.ensureProgress();
    await _cases.ensureCounter();
    await _sync.sendNow();
  }, done: 'The cases are set up, and on the server');

  // --- serverWins

  /// Renames the first tag here.
  Future<void> renameTagHere() => _withTag(
    (tag) => _act(
      'Renaming the tag',
      () async {
        await _cases.renameTag(tag, tag.name == 'office' ? 'desk' : 'office');
      },
      done: 'Renamed here',
      next: 'Now let the other device rename it too.',
    ),
  );

  /// The other device renames the first tag on the server.
  Future<void> renameTagElsewhere() => _withTag(
    (tag) => _act(
      'Renaming the tag elsewhere',
      () => _actions.editElsewhere(CaseKinds.tags, tag.id, {'name': 'team'}),
      done: 'Another device renamed “${tag.name}” to “team”',
      next: 'Press Send now: serverWins keeps “team”.',
    ),
  );

  // --- clientWins

  /// This device's preferences, changed here.
  Future<void> setPreferences({
    String? theme,
    bool? compact,
    bool? notifications,
  }) => _act(
    'Changing the preferences',
    () => _cases.setPreferences(
      theme: theme,
      compact: compact,
      notifications: notifications,
    ),
    done: 'Changed here',
  );

  /// The other device changes this device's preferences on the server.
  Future<void> changePreferencesElsewhere() => _act(
    'Changing the preferences elsewhere',
    () async {
      final id = (await _cases.ensurePreferences()).id;
      await _actions.editElsewhere(CaseKinds.preferences, id, {
        'theme': 'dark',
        'notifications': false,
      });
    },
    done: 'Another device set the theme to dark and notifications off',
    // Case C4 (docs/cases.md): the edit here comes first. Made after this,
    // it is based on the other device's version, which live updates have
    // pulled by then, and nothing conflicts.
    next:
        'Press Send now: clientWins forces the preferences you changed here '
        'first. Changed only now, they are based on the other device\'s, '
        'which live updates bring at once, and nothing conflicts.',
  );

  // --- lastWriteWins

  /// How far this device's clock is off from now on.
  void setSkew(Duration skew) {
    _cases.clockSkew = skew;
    _emit(value.copyWith(skew: skew));
  }

  /// Ten pages read here, stamped with this device's clock.
  Future<void> readHere() => _act('Turning pages', () async {
    final progress = await _cases.ensureProgress();
    await _cases.setPage(progress.page + 10);
  }, done: 'Ten pages read here');

  /// The other device turns 25 pages on the server — from the server's
  /// page, all it knows: the pages read here and not sent yet are this
  /// device's alone. It turned them from this device's row, and the story
  /// read `here: 10 server: 35`, a page nobody else had (QA round 3's N2);
  /// C6's "+2 elsewhere" reads the server's slots first the same way.
  Future<void> readElsewhere() => _act(
    'Turning pages elsewhere',
    () async {
      final progress = await _cases.ensureProgress();
      final server = await _actions.fetch(CaseKinds.progress, progress.id);
      final page = switch (server?['page']) {
        final num page => page.toInt(),
        _ => 0,
      };
      await _actions.editElsewhere(CaseKinds.progress, progress.id, {
        'page': (page + 25).clamp(0, progress.pages),
      });
    },
    done: 'Another device turned 25 pages',
    next: 'Press Send now.',
  );

  // --- merge

  /// One more here, in this device's slot.
  Future<void> incrementHere() =>
      _act('Counting', _cases.increment, done: 'One more here');

  /// Two more on the other device, in its own slot.
  Future<void> incrementElsewhere() => _act(
    'Counting elsewhere',
    () async {
      final counter = await _cases.ensureCounter();
      final server = await _actions.fetch(CaseKinds.counters, counter.id);
      final counts = slotsOf(server?['counts']);
      await _actions.editElsewhere(CaseKinds.counters, counter.id, {
        'counts': {
          ...counts,
          LabActions.device: (counts[LabActions.device] ?? 0) + 2,
        },
      });
    },
    done: 'Two more on the other device',
    next: 'Press Send now.',
  );

  // --- Pulling and live updates

  /// The other device writes [manyRows] tags at once.
  ///
  /// Cases P1 and P2 (docs/cases.md): 24 pages of 50, each moving the
  /// cursor — so a pull cut off after one goes on where it stopped.
  Future<void> addManyElsewhere() => _act(
    'Adding the tags elsewhere',
    () => _actions.seed(
      CaseKinds.tags,
      manyRows,
      prefix: 'bulk',
      fields: _tagFields,
    ),
    done: 'Another device added ${_count(manyRows)} tags',
    next: 'Press Get changes: they arrive page by page.',
  );

  /// The tags' next pull fails after its first page (case P2).
  ///
  /// Scoped to the tags — a pull runs every kind at once, and a cut
  /// counted over all of them lands on whichever kind asks second — and
  /// failing as many attempts as the transport makes, so the page after
  /// the first fails the run instead of being retried away.
  Future<void> cutAfterFirstPage() => _act(
    'Arming the cut',
    () => _actions.failListsAfter(
      kind: CaseKinds.tags,
      requests: SyncService.requestAttempts,
    ),
    done: "Armed: the tags' next pull stops after one page",
    next:
        'Add the tags, then press Get changes twice: the first run fails '
        'after one page, the second pulls the rest from its cursor.',
  );

  /// The other device makes [burst] changes at once.
  ///
  /// Case L2 (docs/cases.md): five frames on `/ws` are collected by the wake
  /// listener into one pull of the kind.
  Future<void> burstElsewhere() => _act(
    'Changing tags elsewhere',
    () => _actions.seed(
      CaseKinds.tags,
      burst,
      prefix: 'burst-${DateTime.now().millisecondsSinceEpoch}',
      fields: _tagFields,
    ),
    done: 'Another device made $burst changes at once',
    next: 'With live updates on, watch the sync log: one pull, not five.',
  );

  // --- Catching up

  /// Case L4 (docs/cases.md): the app is taken off screen through the
  /// binding — what switching to another browser tab does — the Lab's other
  /// device adds a tag meanwhile, and a moment later the app is back: the
  /// session's `AppLifecycleSyncHandler` sets off its catch-up, the run
  /// named "Back on screen", which brings the tag.
  Future<void> awayAndBack() => _act(
    'Taking the app away',
    () => _catchingUp(
      SyncService.backOnScreenRun,
      whileAway,
      tag: 'While the app was away',
    ),
    done: 'Back on screen: the app caught up',
    next:
        'Open the last run: "Back on screen" brought the tag. Live updates '
        'were off for the moment, so nothing else could.',
  );

  /// Case L5 (docs/cases.md): the network drops — as the demo's platform
  /// says it (`DemoConnectivity`), not the machine's — the Lab's other
  /// device adds a tag meanwhile, and the network is back: the session's
  /// `NetworkSyncHandler` sets off its catch-up, the run named "The network
  /// is back", which brings the tag.
  Future<void> dropTheNetwork() => _act(
    'Dropping the network',
    () => _catchingUp(
      SyncService.networkBackRun,
      (meanwhile) => _network.whileOffline(meanwhile),
      tag: 'While the network was down',
    ),
    done: 'The network is back: the app caught up',
    next:
        'Open the last run: "The network is back" brought the tag. Live '
        'updates were off for the moment, so nothing else could.',
  );

  /// Case L6 (docs/cases.md): the readings are woken over the backend's
  /// socket.io feed. `/ws` is off for the moment — it would not wake the
  /// readings anyway, but nothing but socket.io should be listening — the
  /// Lab's other device writes a reading, and the first pull over socket.io
  /// after it brings it: "Live update (socket.io)" — or the catch-up after
  /// connecting, when the feed had just connected. With live updates off in
  /// the sync panel the socket.io feed is off too, and the button says so
  /// instead. In a tab that follows, the lead tab's feed pulls it: nothing
  /// to wait for.
  Future<void> readingOverSocketIo() async {
    final socketIo = _sync.socketIo;
    final follower = _sync.value.follower;
    if (!follower && (socketIo == null || !socketIo.enabled)) {
      _emit(
        value.withMessage(
          LabNeedsMessage(
            'Switch live updates on first',
            detail:
                "The readings' wakes come over socket.io, which the sync "
                "panel's Live updates switch turns on and off with /ws.",
          ),
        ),
      );
      return;
    }
    String? run;
    await _act(
      'Writing a reading elsewhere',
      () async {
        final live = _sync.live;
        final wasLive = live.enabled;
        if (wasLive) await live.setEnabled(enabled: false);
        try {
          Future<void> write() => _actions.seed(
            FeatureKinds.readings,
            1,
            prefix: 'socket-io-${DateTime.now().millisecondsSinceEpoch}',
            fields: {
              'sensor': 'thermometer',
              'value': 21.5,
              'taken_at': DateTime.now().toUtc().toIso8601String(),
            },
          );
          if (follower) {
            await write();
            return;
          }
          run =
              await _pulledOverSocketIo(write) ??
              (throw StateError(
                'nothing was pulled over socket.io within 30 s — see the sync '
                'log',
              ));
        } finally {
          if (wasLive) await live.setEnabled(enabled: true);
        }
      },
      done: follower
          ? 'Another device wrote a reading'
          : 'A reading arrived over socket.io',
      nextOf: () => run == null
          ? 'The tab that runs the sync pulls it, over its socket.io feed.'
          : 'Open the last run: "$run" brought it. /ws was off for the '
                'moment, so nothing else could.',
    );
  }

  /// The demo's network: installed at bootstrap — and by a test of L5.
  static DemoConnectivity get _network =>
      DemoConnectivity.installed ??
      (throw StateError("The demo's network is not installed"));

  /// The Lab's other device adds a tag named [tag] while [around] keeps the
  /// app away or offline, and this waits for the catch-up — the service's
  /// call of [what] — to end. Live updates are off meanwhile, when they
  /// were on: a wake would pull the tag before the catch-up could, and the
  /// case would show nothing. A tab that follows waits for nothing: the
  /// lead tab runs its catch-ups.
  Future<void> _catchingUp(
    String what,
    Future<void> Function(Future<void> Function() meanwhile) around, {
    required String tag,
  }) async {
    final live = _sync.live;
    final wasLive = live.enabled;
    if (wasLive) await live.setEnabled(enabled: false);
    try {
      final caughtUp = _sync.value.follower ? null : _callEnded(what);
      await around(
        () => _actions.seed(
          CaseKinds.tags,
          1,
          prefix: 'catch-up-${DateTime.now().millisecondsSinceEpoch}',
          fields: {..._tagFields, 'name': tag},
        ),
      );
      await caughtUp;
    } finally {
      if (wasLive) await live.setEnabled(enabled: true);
    }
  }

  /// Completes when the service's next call of [what] ends — or, when none
  /// comes, after a while.
  Future<void> _callEnded(String what) => _sync.calls
      .firstWhere((note) => note.what == what && note.ended)
      .timeout(const Duration(seconds: 30))
      .then<void>((_) {}, onError: (Object _) {});

  /// Runs [write], and waits for the first pull over socket.io that started
  /// since — a live update, or the catch-up after connecting when it had not
  /// started yet (a wake before a catch-up starts is part of it) — to end:
  /// that one brought what [write] wrote. Its name, or `null` when none came
  /// within a while.
  Future<String?> _pulledOverSocketIo(Future<void> Function() write) async {
    const overSocketIo = {
      SyncService.socketIoUpdateRun,
      SyncService.socketIoCatchUpRun,
    };
    // The calls that start from now on: the write follows at once.
    final since = <int>{};
    final pulled = Completer<String?>();
    final calls = _sync.calls.listen((note) {
      if (!overSocketIo.contains(note.what) || pulled.isCompleted) return;
      if (!note.ended) {
        since.add(note.id);
      } else if (since.contains(note.id)) {
        pulled.complete(note.what);
      }
    });
    try {
      await write();
      return await pulled.future.timeout(
        const Duration(seconds: 30),
        onTimeout: () => null,
      );
    } finally {
      await calls.cancel();
    }
  }

  // --- Sending

  /// Sends what is queued: the case's conflict happens here.
  Future<void> sendNow() => _quietly(_sync.sendNow);

  /// Pulls what changed.
  Future<void> getChanges() => _quietly(_sync.getChanges);

  /// The page showed the message.
  void clearMessage() {
    if (!isClosed && value.message != null) emit(value.withMessage(null));
  }

  /// The tag the serverWins case renames: the one that started as "work".
  Tag? get caseTag {
    final id = _cases.tagId('work');
    for (final tag in value.tags) {
      if (tag.id == id) return tag;
    }
    return null;
  }

  Future<void> _withTag(Future<void> Function(Tag tag) then) async {
    final tag = caseTag;
    if (tag == null) {
      _emit(
        value.withMessage(
          LabNeedsMessage(
            'Set the cases up first',
            detail: 'The other device can only rename a tag the server has.',
          ),
        ),
      );
      return;
    }
    await then(tag);
  }

  /// A run of the sync: how it went is the sync's own message.
  Future<void> _quietly(Future<Object?> Function() run) async {
    if (isClosed || value.busy) return;
    _emit(value.copyWith(busy: true));
    try {
      await run();
    } on Object {
      // The run said how it failed, in the sync's message.
    }
    _emit(value.copyWith(busy: false));
  }

  /// Runs [action] as the button's work, and says how it went: [done] and
  /// [next] — or, for what only the work knows, [nextOf], asked after it.
  Future<void> _act(
    String what,
    Future<void> Function() action, {
    required String done,
    String next = '',
    String Function()? nextOf,
  }) async {
    if (isClosed || value.busy) return;
    _emit(value.copyWith(busy: true));
    Message message;
    try {
      await action();
      message = LabDoneMessage(done, next: nextOf?.call() ?? next);
    } on Object catch (error) {
      message = LabFailedMessage(what, error);
    }
    _emit(value.copyWith(busy: false).withMessage(message));
  }

  void _emit(CasesState state) {
    if (!isClosed) emit(state);
  }

  static String _count(int n) =>
      n < 1000 ? '$n' : '${n ~/ 1000},${(n % 1000).toString().padLeft(3, '0')}';

  @override
  Future<void> close() async {
    if (isClosed) return;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    await super.close();
  }
}
