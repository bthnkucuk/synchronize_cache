import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../app/device.dart';
import '../auth/user_names.dart';
import '../database/database_files.dart';
import 'device_settings.dart';
import 'session.dart';

/// A name nobody can sign in with — see [normalizeUserName].
final class const InvalidUserName(final String name) implements Exception {
  @override
  String toString() => '"$name" is not a user name: $userNameRule.';
}

/// Who is signed in on this device, and the switch from one user to another.
///
/// It sits above the whole widget tree; the screens below read the
/// [session]'s parts and never learn that a switch happened — they are
/// rebuilt for the new session instead. A switch is: close the old session
/// (after its screens are gone), open the new user's, remember them.
///
/// Requests are applied one after the other, so tapping two users quickly
/// ends with the second one signed in and nothing opened twice.
final class SessionController extends ChangeNotifier {
  /// [openSession] opens a user's session — `Session.open` in the app.
  /// [deleteDatabase] and [releaseScreens] are for tests: by default a
  /// forgotten user's database is deleted from the platform's storage, and
  /// a closing session waits for the end of the frame that removed its
  /// screens.
  SessionController({
    required this.device,
    required this._settings,
    required this._openSession,
    Future<void> Function(String databaseName)? deleteDatabase,
    Future<void> Function()? releaseScreens,
  }) : _deleteDatabase = deleteDatabase ?? deleteDatabaseNamed,
       _releaseScreens = releaseScreens ?? _nextFrame;

  /// Which device this is. The user databases are named after it too.
  final Device device;

  final DeviceSettings _settings;
  final Future<Session> Function(String userId) _openSession;
  final Future<void> Function(String databaseName) _deleteDatabase;

  /// Completes once the screens of a session that was just taken away are
  /// gone, so none of them still listens to its database when it closes.
  final Future<void> Function() _releaseScreens;

  Session? _session;
  String? _opening;
  Object? _error;
  List<String> _knownUsers = const [];
  Future<void>? _inFlight;

  /// The signed-in user's session, `null` while nobody is signed in — or
  /// while [opening] is.
  Session? get session => _session;

  /// The user whose session is being opened right now.
  String? get opening => _opening;

  /// Why the last sign-in did not work, until the next one starts.
  Object? get error => _error;

  /// The users who signed in on this device, first sign-in first.
  List<String> get knownUsers => _knownUsers;

  /// Signs in whoever was signed in when the app last ran, if anybody.
  Future<void> restore() => _serialized(() async {
    _knownUsers = await _settings.knownUsers();
    final last = await _settings.lastUser();
    if (last == null) {
      notifyListeners();
      return;
    }
    await _switchTo(last);
  });

  /// Signs [name] in, closing the session of whoever was signed in before
  /// and signing them out on the server.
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
    final credentials = _session?.credentials;
    await _closeSession();
    await credentials?.signOut();
    await _settings.forgetLastUser();
    notifyListeners();
  });

  /// Deletes [userId]'s database from this device and forgets them here.
  ///
  /// Signs them out first when they are signed in. What was never sent is
  /// gone with the database; what reached the server comes back at their
  /// next sign-in, with a full pull.
  Future<void> forget(String userId) => _serialized(() async {
    if (_session?.userId == userId) {
      final credentials = _session!.credentials;
      await _closeSession();
      await credentials.signOut();
    }
    await _deleteDatabase(device.databaseNameFor(userId));
    await _settings.forgetUser(userId);
    _knownUsers = await _settings.knownUsers();
    notifyListeners();
  });

  Future<void> _switchTo(String userId) async {
    if (_session?.userId == userId) return;
    _opening = userId;
    _error = null;
    // The screens say whose data is opening from the first moment on.
    notifyListeners();
    // The one leaving is signed out, as by Sign out: left valid on the
    // server, their token would outlive the session that used it, and every
    // switch on a shared device would leave one more behind. Their data
    // stays, for their next sign-in, which gets a new token.
    final leaving = _session?.credentials;
    await _closeSession();
    await leaving?.signOut();
    try {
      _session = await _openSession(userId);
      await _settings.rememberSignIn(userId);
      _knownUsers = await _settings.knownUsers();
    } on Object catch (error) {
      _error = error;
    } finally {
      _opening = null;
      notifyListeners();
    }
  }

  /// Takes the session away from the screens, waits until they are gone,
  /// then closes it.
  Future<void> _closeSession() async {
    final closing = _session;
    if (closing == null) return;
    _session = null;
    notifyListeners();
    await _releaseScreens();
    await closing.close();
  }

  /// Runs [action] once nothing else of this controller is running.
  ///
  /// With nothing in flight it starts right away, in the caller's own zone —
  /// a widget test's fake-async zone included, where a step chained onto a
  /// future from another zone would never run.
  Future<void> _serialized(Future<void> Function() action) async {
    for (var running = _inFlight; running != null; running = _inFlight) {
      try {
        await running;
      } on Object {
        // The caller of that step got its failure; this one waited only for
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

  /// The end of the frame that removes the screens a notification took the
  /// session from — their subscriptions are cancelled in it.
  static Future<void> _nextFrame() => SchedulerBinding.instance.endOfFrame;

  @override
  void dispose() {
    final open = _session;
    _session = null;
    // Nothing is left to wait for it: the app is going away.
    if (open != null) unawaited(open.close());
    super.dispose();
  }
}
