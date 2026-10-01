import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:connectivity_plus/connectivity_plus.dart' show Connectivity;
import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/config/router/coordinator.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/database_files.dart';
import 'package:docs_example/database/device_database.dart';
import 'package:docs_example/features/demo/demo_windows.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/session/failures/session_failure.dart';
import 'package:docs_example/features/session/model/user_names.dart';
import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:get_it/get_it.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// A name nobody can sign in with — see [normalizeUserName].
final class const InvalidUserName(final String name) implements Exception {
  @override
  String toString() => '"$name" is not a user name: $userNameRule.';
}

/// Who is signed in on this device, and what is under way.
@immutable
final class SessionState {
  const new({
    this.session,
    this.opening,
    this.message,
    this.knownUsers = const [],
  });

  /// The signed-in user's session; `null` while nobody is — or while
  /// [opening] is.
  final Session? session;

  /// The user whose session is being opened right now.
  final String? opening;

  /// Why the last sign-in did not work, until the next one starts: shown on
  /// the sign-in, under the users.
  final SessionFailure? message;

  /// The users who signed in on this device, first sign-in first.
  final List<String> knownUsers;

  bool get signedIn => session != null;

  /// Who is signed in.
  String? get userId => session?.userId;

  @override
  bool operator ==(Object other) =>
      other is SessionState &&
      identical(other.session, session) &&
      other.opening == opening &&
      other.message == message &&
      listEquals(other.knownUsers, knownUsers);

  @override
  int get hashCode => Object.hash(
    identityHashCode(session),
    opening,
    message,
    Object.hashAll(knownUsers),
  );

  @override
  String toString() =>
      'SessionState(${userId ?? 'nobody'}'
      '${opening == null ? '' : ', opening $opening'}'
      '${message == null ? '' : ', ${message!.code}'})';
}

/// Who is signed in on this device, and the switch from one user to another.
///
/// The screens read the session and never learn that a switch happened:
/// they are rebuilt for the new one instead. A switch is: close the old
/// session (after its screens are gone), open the new user's, remember them.
/// Requests are applied one after the other, so tapping two users quickly
/// ends with the second one signed in and nothing opened twice.
final class SessionCubit extends CubitSignal<SessionState> {
  /// [openSession] opens a user's session — `Session.open` in the app.
  /// [deleteDatabase] and [releaseScreens] are for tests: by default a
  /// forgotten user's database is deleted from the platform's storage, and
  /// a closing session waits for the end of the frame that removed its
  /// screens.
  new({
    required this.device,
    required this._settings,
    required this._openSession,
    Future<void> Function(String databaseName)? deleteDatabase,
    Future<void> Function()? releaseScreens,
  }) : _deleteDatabase = deleteDatabase ?? deleteDatabaseNamed,
       _releaseScreens = releaseScreens ?? _nextFrame,
       super(
         initialState: const SessionState(),
         options: const SignalOptions(name: 'SessionCubit'),
       );

  /// Which device this is. The user databases are named after it.
  final Device device;

  final DeviceSettings _settings;
  final Future<Session> Function(String userId) _openSession;
  final Future<void> Function(String databaseName) _deleteDatabase;

  /// Completes once the screens of a session that was just taken away are
  /// gone, so none of them still listens to its database when it closes.
  final Future<void> Function() _releaseScreens;

  final _ready = Completer<void>();
  Future<void>? _inFlight;

  /// Completes once [restore] has signed in whoever was signed in when the
  /// app last ran — or found nobody. The router's guard waits for it, so a
  /// refresh of a signed-in screen does not flash the sign-in.
  Future<void> get ready => _ready.future;

  /// Whether [ready] has completed: a guard that finds it has does not
  /// wait for a future at all.
  bool get isReady => _ready.isCompleted;

  /// Signs in whoever was signed in when the app last ran, if anybody.
  Future<void> restore() => _serialized(() async {
    try {
      final known = await _settings.knownUsers();
      final last = await _settings.lastUser();
      if (last == null) {
        _emitSettled(knownUsers: known);
        return;
      }
      log(LogTopic.session, 'Signing $last in again');
      await _switchTo(last);
    } on Object catch (error, stackTrace) {
      log(
        LogTopic.session,
        'Who was signed in could not be read',
        level: LogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
      _emitSettled(message: RestoreFailure('$error'));
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  });

  /// Signs [name] in, closing the session of whoever was signed in before.
  ///
  /// Throws [InvalidUserName] for a name the backend would refuse. Signing
  /// in the user who already is does nothing.
  Future<void> signIn(String name) {
    final userId = normalizeUserName(name);
    if (userId == null) return Future.error(InvalidUserName(name));
    return _serialized(() => _switchTo(userId));
  }

  /// Closes the session and opens it again: the same user, the same data
  /// on this device — a sign-in anew, without a reload. What experiment 15
  /// does while a slow sync runs: a session closes under a run. It signed
  /// another demo user in (alice), whose data is not the reader's to touch
  /// (QA round 3).
  Future<void> signInAgain() => _serialized(() async {
    final userId = value.session?.userId;
    if (userId != null) await _switchTo(userId, again: true);
  });

  /// Closes the session and tells the server the token is done with. The
  /// user's data stays on the device for their next sign-in — unsent changes
  /// included.
  Future<void> signOut() => _serialized(() async {
    final session = value.session;
    if (session == null) return;
    await _closeSession();
    await session.credentials.signOut();
    await _settings.forgetLastUser();
    log(LogTopic.session, '${session.userId} signed out');
  });

  /// Deletes [userId]'s database from this device and forgets them here.
  ///
  /// Signs them out first when they are signed in. What was never sent is
  /// gone with the database; what reached the server comes back at their
  /// next sign-in, with a full pull.
  Future<void> forget(String userId) => _serialized(() async {
    final session = value.session;
    if (session?.userId == userId) {
      await _closeSession();
      await session!.credentials.signOut();
    }
    await _deleteDatabase(device.databaseNameFor(userId));
    await _settings.forgetUser(userId);
    _emitSettled(knownUsers: await _settings.knownUsers());
    log(LogTopic.session, '$userId forgotten on ${device.label}');
  });

  /// Opens [userId]'s session in place of the one open — nothing to do
  /// when it is theirs already, unless [again].
  Future<void> _switchTo(String userId, {bool again = false}) async {
    if (!again && value.session?.userId == userId) return;
    // One state takes the old session away and says whose data is opening,
    // so the screens never see the old user and the new one at once.
    await _closeSession(opening: userId);
    try {
      final session = await _openSession(userId);
      try {
        await _settings.rememberSignIn(userId);
        final known = await _settings.knownUsers();
        _emitSettled(session: session, knownUsers: known);
      } on Object {
        // Nobody holds a session the device could not remember: closed,
        // or its sync and its live feed would go on unseen (QA round 5,
        // N36: the device's database refused the write).
        await session.close();
        rethrow;
      }
    } on Object catch (error, stackTrace) {
      log(
        LogTopic.session,
        '$userId could not be signed in',
        level: LogLevel.error,
        error: error,
        stackTrace: stackTrace,
      );
      _emitSettled(message: SignInFailure(userId, error));
    }
  }

  /// Emits a state nothing is under way in.
  void _emitSettled({
    Session? session,
    SessionFailure? message,
    List<String>? knownUsers,
  }) {
    if (isClosed) return;
    emit(
      SessionState(
        session: session,
        message: message,
        knownUsers: knownUsers ?? value.knownUsers,
      ),
    );
  }

  /// Takes the session away from the screens — saying that [opening] is
  /// being opened next, when a switch is under way — waits until they are
  /// gone, then closes it.
  Future<void> _closeSession({String? opening}) async {
    final closing = value.session;
    emit(SessionState(opening: opening, knownUsers: value.knownUsers));
    if (closing == null) return;
    await _releaseScreens();
    await closing.close();
  }

  /// Runs [action] once nothing else of this cubit is running.
  ///
  /// With nothing in flight it starts right away, in the caller's own zone —
  /// a widget test's fake-async zone included, where a step chained onto a
  /// future from another zone would never run.
  Future<void> _serialized(Future<void> Function() action) async {
    for (var running = _inFlight; running != null; running = _inFlight) {
      try {
        await running;
      } on Object {
        // The caller of that step got its failure; this one only waited for
        // it to be over.
      }
    }
    final current = action();
    _inFlight = current;
    try {
      await current;
    } finally {
      if (identical(_inFlight, current)) _inFlight = null;
    }
  }

  /// The end of the frame that removes the screens a state change took the
  /// session from — their subscriptions are cancelled in it.
  static Future<void> _nextFrame() => SchedulerBinding.instance.endOfFrame;

  @override
  Future<void> close() async {
    if (isClosed) return;
    final open = value.session;
    await super.close();
    // Nothing is left to wait for it: the app is going away.
    if (open != null) await open.close();
  }
}

/// A device's session, as [DeviceSessions] keeps it: the switch between its
/// users, and what closing it closes besides — its own settings database.
typedef OpenedDevice = ({SessionCubit session, Future<void> Function() close});

/// What makes the session of a device with a window on the page — the
/// app's own ([DeviceSessions.platform]): the device's settings, signed in
/// again at once, and its users' sessions against the backend. A test
/// registers one of its own in `DI`: databases in memory, a backend in
/// memory.
final class DeviceSessionMaker {
  const new(this.open);

  /// Opens [device]'s session; [page] says it is the page's own device,
  /// whose settings are the site's device database.
  final OpenedDevice Function(Device device, {required bool page}) open;
}

/// The sessions of the devices with a window on the page — `DI.sessions`:
/// one [SessionCubit] per device, each over that device's own settings
/// (who signed in there, who is known there) and its users' databases,
/// each with its own sync engine, live feed and network switch.
///
/// The page's own device keeps the cubit the app registers for it
/// (`DI<SessionCubit>()`, a test's own): what the demo always had. Any
/// other device gets one the first time its window asks, made by the
/// registered [DeviceSessionMaker] — the platform's by default: that
/// device's own settings database, `docs_example_b__device`, the one a
/// `?device=B` tab opens. Closing a window closes its device's session and
/// that database; the user stays remembered on that device.
final class DeviceSessions {
  final Map<String, OpenedDevice> _others = {};

  /// The session of [window]'s device, made the first time it is asked for.
  SessionCubit of(DemoWindow window) =>
      ofDevice(window.device, page: window.page);

  /// The session of [device] — the page's own when [page].
  SessionCubit ofDevice(Device device, {required bool page}) {
    if (page) return _page();
    return (_others[device.id] ??= _maker.open(device, page: false)).session;
  }

  /// The page's own device's session, made and registered the first time.
  SessionCubit _page() {
    final di = GetIt.I;
    if (!di.isRegistered<SessionCubit>()) {
      di.registerSingleton<SessionCubit>(
        _maker.open(di<Device>(), page: true).session,
      );
    }
    return di<SessionCubit>();
  }

  DeviceSessionMaker get _maker => GetIt.I.isRegistered<DeviceSessionMaker>()
      ? GetIt.I<DeviceSessionMaker>()
      : const DeviceSessionMaker(platform);

  /// Closes the session of [window]'s device: its window was closed.
  Future<void> close(DemoWindow window) async {
    if (window.page) {
      await _closePage();
      return;
    }
    final opened = _others.remove(window.id);
    if (opened != null) await opened.close();
  }

  /// Closes every device's session: the app is going away.
  Future<void> closeAll() async {
    for (final id in [..._others.keys]) {
      await _others.remove(id)!.close();
    }
    await _closePage();
  }

  static Future<void> _closePage() async {
    final di = GetIt.I;
    if (!di.isRegistered<SessionCubit>()) return;
    await di<SessionCubit>().close();
    await di.unregister<SessionCubit>();
  }

  /// What the platform's sessions of [device] are opened with: the backend
  /// of the build, sign-ins through the device's network switch like every
  /// other request of the demo, the tabs of the device taking turns — and,
  /// as an app's sessions do, the app's lifecycle and the device's network
  /// followed: back on screen, or the network back, a session catches up
  /// (cases L4 and L5).
  static SessionEnvironment platformEnvironment(Device device) =>
      SessionEnvironment(
        backendUrl: Uri.parse(Env.backendUrl),
        device: device,
        // Two tabs of one device share its databases: one of them sends.
        leadership: acquireSyncLeadership,
        followLifecycle: true,
        // The plugin's, over the demo's platform (`DemoConnectivity`,
        // installed at bootstrap).
        connectivity: Connectivity(),
        // The readings' wakes come over the backend's socket.io feed.
        socketIoUpdates: true,
      );

  /// The platform's sessions: the page's own device's settings, or a
  /// database of its own for another device; sign-ins and syncs against
  /// the backend of the build ([Env.backendUrl]), each device through a
  /// network switch of its own ([platformEnvironment]). Whoever was signed
  /// in last on the device is signed in again at once.
  static OpenedDevice platform(Device device, {required bool page}) {
    final di = GetIt.I;
    final deviceDb = page
        ? null
        : DeviceDatabase.open(name: device.settingsDatabaseName);
    final environment = platformEnvironment(device);
    final session = SessionCubit(
      device: device,
      settings: deviceDb == null
          ? di<DeviceSettings>()
          : DeviceSettings(deviceDb),
      openSession: (userId) => Session.open(environment, userId: userId),
    );
    unawaited(session.restore());
    return (
      session: session,
      close: () async {
        await session.close();
        await deviceDb?.close();
      },
    );
  }
}

/// The demo's sessions by name — `DI.sessions`, `DI.session`.
///
/// The sessions are the demo's, and so is this: their code — the user
/// databases, the sync and its packages — is a part the web build
/// downloads the first time the demo opens, and the landing page and the
/// docs never need it. A device's session is made the first time the demo
/// asks for it, and signs in again whoever was signed in there when the
/// app last ran — on a native build, which loads every part before its
/// first frame, the page's own device at startup, as it always was. A test
/// registers its own first.
extension SessionDI on GetIt {
  /// Every device's session.
  DeviceSessions get sessions {
    if (!isRegistered<DeviceSessions>()) {
      registerSingleton<DeviceSessions>(DeviceSessions());
    }
    return get<DeviceSessions>();
  }

  /// The session of the window the router drives — the focused one: what
  /// the redirect rules and a route's own actions read. A screen reads its
  /// own window's ([WindowSession.session]).
  SessionCubit get session {
    if (isRegistered<AppCoordinator>()) {
      return sessions.of(get<AppCoordinator>().module.windows.target);
    }
    // No router: the page's own device, as when there was one window.
    if (isRegistered<SessionCubit>()) return get<SessionCubit>();
    return sessions.ofDevice(get<Device>(), page: true);
  }
}

/// A window's device's session.
extension WindowSession on DemoWindow {
  /// The session of this window's device: its users, its databases, its
  /// sync.
  SessionCubit get session => GetIt.I.sessions.of(this);
}
