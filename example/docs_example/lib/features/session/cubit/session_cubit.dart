import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/core/logging/logging.dart';
import 'package:docs_example/database/database_files.dart';
import 'package:docs_example/features/session/data/device_settings.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/session/failures/session_failure.dart';
import 'package:docs_example/features/session/model/user_names.dart';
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

  Future<void> _switchTo(String userId) async {
    if (value.session?.userId == userId) return;
    // One state takes the old session away and says whose data is opening,
    // so the screens never see the old user and the new one at once.
    await _closeSession(opening: userId);
    try {
      final session = await _openSession(userId);
      await _settings.rememberSignIn(userId);
      _emitSettled(session: session, knownUsers: await _settings.knownUsers());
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

/// The demo's session by name — `DI.session`.
///
/// The session is the demo's, and so is this: its code — the user
/// databases, the sync and its packages — is a part the web build downloads
/// the first time the demo opens, and the landing page and the docs never
/// need it. It is made the first time the demo asks for it, from the
/// device's services, and signs in again whoever was signed in when the app
/// last ran — on a native build, which loads every part before its first
/// frame, that is at startup, as it always was. A test registers its own
/// first.
extension SessionDI on GetIt {
  SessionCubit get session {
    if (!isRegistered<SessionCubit>()) {
      registerSingleton<SessionCubit>(_deviceSession());
    }
    return get<SessionCubit>();
  }

  SessionCubit _deviceSession() {
    final device = get<Device>();
    // Sign-ins go through the device's network switch, like every other
    // request of the demo.
    final environment = SessionEnvironment(
      backendUrl: Uri.parse(Env.backendUrl),
      device: device,
    );
    final session = SessionCubit(
      device: device,
      settings: get<DeviceSettings>(),
      openSession: (userId) => Session.open(environment, userId: userId),
    );
    unawaited(session.restore());
    return session;
  }
}
