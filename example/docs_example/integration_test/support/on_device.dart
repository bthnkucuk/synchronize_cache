/// What the device tests share: the backend of the build, the Lab's other
/// device writing on it, a user's session opened as the app opens it, the
/// app's lifecycle as the platform reports it, and the Mac's side of the
/// run (`tool/simulator_host.dart`) when it was given one — on an iPhone
/// simulator or an Android emulator.
///
/// Every test signs in as a user of the device rounds ([testUser]: `ios-b`,
/// `ios-c`, … on iOS, `android-b` on Android), never as the people who use
/// the demo, and on a device of its own ([testDevice]): the app's own
/// device (A) and its databases are left alone.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:docs_example/config/env/env.dart';
import 'package:docs_example/core/device.dart';
import 'package:docs_example/features/lab/data/lab_actions.dart';
import 'package:docs_example/features/session/cubit/session_cubit.dart';
import 'package:docs_example/features/session/data/session.dart';
import 'package:docs_example/features/sync/cubit/sync_service.dart';
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

/// The platform the tests run on, as their lines and users name it: `ios`,
/// `android`.
final platformName = Platform.isAndroid ? 'android' : 'ios';

/// The device the tests are: its databases (`docs_example_ios_<user>`,
/// `docs_example_android_<user>`) are not those of the app's own device
/// (A).
final testDevice = Device(platformName.toUpperCase());

/// The user a test signs in as: [ios] on iOS — `ios-b` … `ios-e`, one per
/// file — and on Android `android-b`, the Android round's one name for the
/// device tests (`android-a` is the tour's).
String testUser(String ios) => Platform.isAndroid ? 'android-b' : ios;

/// What comes to the front while the app is away: Safari on iOS, the
/// launcher on Android (`tool/simulator_host.dart`).
final otherApp = Platform.isAndroid ? 'the launcher' : 'Safari';

/// The backend the build talks to — the demo backend on the Mac, which a
/// simulator reaches as `localhost` and an emulator as `10.0.2.2`
/// ([Env.backendUrl], `--dart-define=BACKEND_URL=http://10.0.2.2:8080`).
final backend = Uri.parse(Env.backendUrl);

/// A line of evidence in the run's output, `[ios] …` or `[android] …` — as
/// the lab's `[scenario] …` lines are on the web.
void say(String line) => debugPrint('[$platformName] $line');

/// A stamp that keeps one run's records apart from the last run's on a
/// backend that lives as long as its process.
String runStamp() => DateTime.now().millisecondsSinceEpoch.toRadixString(36);

/// Whether [condition] holds within [timeout], looked at every 50 ms.
Future<bool> eventually(
  FutureOr<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 20),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await condition()) {
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  return true;
}

/// [user]'s session on this device as the app opens it: `Session.open` with
/// the platform's environment ([DeviceSessions.platformEnvironment]) — the
/// backend of the build, the app's lifecycle and the device's network
/// followed, the live feed over the platform's socket, this device leading
/// — once its first pull is over: the live feed's catch-up after it
/// connected ("Live updates connected", a full resync on a new database),
/// or "Pull at start" with live updates off. Not merely idle: the feed
/// connects a moment after the session opened, and its catch-up then
/// takes in every wake that comes meanwhile.
Future<Session> openSession(String user) async {
  final opened = DateTime.now();
  final session = await Session.open(
    DeviceSessions.platformEnvironment(testDevice),
    userId: user,
  );
  final settled = await eventually(() {
    session.sync.runs.flush();
    final first = session.sync.runs.value.runs.any(
      (run) =>
          !run.running &&
          !run.startedAt.isBefore(opened) &&
          (run.what == SyncService.catchUpRun ||
              run.what == SyncService.startRun),
    );
    return first && idle(session);
  }, timeout: const Duration(seconds: 30));
  if (!settled) {
    await session.close();
    throw StateError('$user: the first pull did not end within 30 s');
  }
  return session;
}

/// Whether [session]'s sync is doing nothing.
bool idle(Session session) {
  final state = session.sync.service.value;
  return state.running.isEmpty && !state.isSyncing;
}

/// The service's calls of [session], as they start: their names, and when.
final class CallTape {
  new(Session session) {
    _following = session.sync.service.calls.listen((note) {
      if (!note.ended) calls.add((note.what, DateTime.now()));
    });
  }

  final List<(String, DateTime)> calls = [];
  late final StreamSubscription<SyncCallNote> _following;

  /// The names of the calls that started between [from] and [to].
  List<String> between(DateTime from, DateTime to) => [
    for (final (what, at) in calls)
      if (!at.isBefore(from) && !at.isAfter(to)) what,
  ];

  /// How many calls named [what] there were.
  int count(String what) => calls.where((call) => call.$1 == what).length;

  Future<void> close() => _following.cancel();
}

/// The finished run of [session]'s sync log named [what] that started after
/// [after], once there is one; `null` when none came within [timeout].
Future<SyncRun?> runOf(
  Session session,
  String what, {
  DateTime? after,
  Duration timeout = const Duration(seconds: 20),
}) async {
  SyncRun? found;
  await eventually(() {
    session.sync.runs.flush();
    found = session.sync.runs.value.runs
        .where(
          (run) =>
              run.what == what &&
              !run.running &&
              (after == null || !run.startedAt.isBefore(after)),
        )
        .firstOrNull;
    return found != null;
  }, timeout: timeout);
  return found;
}

/// [run] in the sync log's words: `"Back on screen" — 0 sent · 1 received …`.
String described(SyncRun? run, String what) => run == null
    ? 'no run named "$what"'
    : '"${runTitle(run)}" — ${runCounts(run)}'
          '${run.failed ? ', failed: ${run.error}' : ''}';

/// The Lab's other device of [user] — `LAB`, the device the demo's Lab
/// writes as ([LabActions.device]) — signed in with a token of its own.
final class OtherDevice {
  new _(this.user, this.token);

  /// Signs [user] in as another device: `POST /auth/login`, a token of its
  /// own, as a second device of a user gets.
  static Future<OtherDevice> of(String user) async {
    final response = await http.post(
      backend.resolve('/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'user': user}),
    );
    if (response.statusCode != 200) {
      throw StateError(
        'POST /auth/login as $user: ${response.statusCode} ${response.body}',
      );
    }
    final token = (jsonDecode(response.body) as Map)['token'] as String;
    return OtherDevice._(user, token);
  }

  final String user;
  final String token;

  /// What every request of this device carries.
  Map<String, String> get headers => {
    'Authorization': 'Bearer $token',
    'Content-Type': 'application/json',
    'X-Device-Id': LabActions.device,
  };

  /// `POST /simulate/seed`: [count] tags at once, `<prefix>-1` …
  /// `<prefix>-<count>`, stamped as this device's.
  Future<void> seedTags(String prefix, int count) async {
    final request = seedTagsRequest(prefix, count);
    final response = await http.post(
      Uri.parse(request['url']! as String),
      headers: headers,
      body: request['body']! as String,
    );
    if (response.statusCode != 200) {
      throw StateError(
        'POST /simulate/seed: ${response.statusCode} ${response.body}',
      );
    }
  }

  /// The same, as a request the Mac sends while the app is away
  /// ([MacSide.trip]).
  Map<String, Object> seedTagsRequest(String prefix, int count) => {
    'url': backend.resolve('/simulate/seed').toString(),
    'headers': headers,
    'body': jsonEncode({'kind': 'tags', 'count': count, 'prefix': prefix}),
  };

  /// `PUT /todos/<id>`: a todo written on this device.
  Future<void> putTodo(String id, String title) async {
    final response = await http.put(
      backend.resolve('/todos/$id'),
      headers: headers,
      body: jsonEncode({
        'id': id,
        'title': title,
        'completed': false,
        'priority': 3,
      }),
    );
    if (response.statusCode >= 300) {
      throw StateError(
        'PUT /todos/$id: ${response.statusCode} ${response.body}',
      );
    }
  }
}

/// The app's lifecycle as the platform reports it — every state each
/// observer of the binding hears, with when.
///
/// Added after a session started, it hears each state after the session's
/// own handlers did: [onState] sees what they made of it.
final class LifecycleTape with WidgetsBindingObserver {
  new({this.onState}) {
    WidgetsBinding.instance.addObserver(this);
  }

  /// Called with every state, as it is heard.
  final void Function(AppLifecycleState state)? onState;

  final List<(AppLifecycleState, DateTime)> states = [];
  final _heard = StreamController<AppLifecycleState>.broadcast();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    states.add((state, DateTime.now()));
    onState?.call(state);
    _heard.add(state);
  }

  /// When [state] was first heard after [after] — waiting for it up to
  /// [timeout]; `null` when it did not come.
  Future<DateTime?> reached(
    AppLifecycleState state, {
    DateTime? after,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    DateTime? firstAt() {
      for (final (heard, at) in states) {
        if (heard == state && (after == null || !at.isBefore(after))) {
          return at;
        }
      }
      return null;
    }

    if (firstAt() case final at?) return at;
    try {
      await _heard.stream
          .firstWhere((heard) => heard == state && firstAt() != null)
          .timeout(timeout);
    } on TimeoutException {
      return null;
    }
    return firstAt();
  }

  /// The states heard, by name, from [from] on.
  List<String> since(DateTime from) => [
    for (final (state, at) in states)
      if (!at.isBefore(from)) state.name,
  ];

  void close() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_heard.close());
  }
}

/// One step of a trip as the Mac made it.
final class const HostStep(
  final String step,
  final DateTime at,
  final bool ok,
  final String detail,
) {
  @override
  String toString() =>
      '$step at ${at.toIso8601String()}${ok ? '' : ' — FAILED'}: $detail';
}

/// The Mac's side of the run: `tool/simulator_host.dart`, given to the
/// build with `--dart-define=SIMULATOR_HOST=http://localhost:<port>` for a
/// simulator, `http://10.0.2.2:<port>` for an emulator.
final class MacSide {
  new _(this.url);

  static const _url = String.fromEnvironment('SIMULATOR_HOST');

  /// The host this run was given, or `null` — a run without one cannot put
  /// another app in front of this one.
  static MacSide? get configured =>
      _url.isEmpty ? null : MacSide._(Uri.parse(_url));

  /// Why a test that needs the host is skipped without one.
  static const missing =
      'needs the Mac side: fvm dart run tool/simulator_host.dart --udid '
      '<udid> (an iPhone simulator; --dart-define=SIMULATOR_HOST='
      'http://localhost:<port>) or --platform android --serial <serial> (an '
      'emulator; SIMULATOR_HOST=http://10.0.2.2:<port>)';

  final Uri url;

  /// Asks the Mac for a trip: another app in front of this one ([otherApp]),
  /// [write] sent [writeAfter] later — as the other device, while the app is
  /// away — and the app back in front once [away] has passed. Returns at
  /// once, before the app has gone: the trip's steps come with [steps].
  Future<int> trip({
    required Duration away,
    Duration writeAfter = const Duration(seconds: 2),
    Map<String, Object>? write,
  }) => _outing('trips', away: away, writeAfter: writeAfter, write: write);

  /// Asks the Mac for a real drop of the network — Android's airplane mode,
  /// the app in front — with [write] sent [writeAfter] later and the
  /// network back once [away] has passed. Returns at once; nothing reaches
  /// the Mac until the network is back, so the drop's steps come with
  /// [steps] afterwards.
  Future<int> drop({
    required Duration away,
    Duration writeAfter = const Duration(seconds: 2),
    Map<String, Object>? write,
  }) => _outing('drops', away: away, writeAfter: writeAfter, write: write);

  Future<int> _outing(
    String kind, {
    required Duration away,
    required Duration writeAfter,
    required Map<String, Object>? write,
  }) async {
    final response = await http.post(
      url.resolve('/$kind'),
      body: jsonEncode({
        'away': away.inMilliseconds / 1000,
        'writeAfter': writeAfter.inMilliseconds / 1000,
        'write': ?write,
      }),
    );
    if (response.statusCode != 201) {
      throw StateError('POST /$kind: ${response.statusCode} ${response.body}');
    }
    return (jsonDecode(response.body) as Map)['id'] as int;
  }

  /// [key] pressed as the device's own — Android's `KEYCODE_BACK` — once
  /// the device took it.
  Future<HostStep> key(String key) => _now('keys', {'key': key});

  /// [link] opened as another app opens it (Android).
  Future<HostStep> link(Uri link) => _now('links', {'url': '$link'});

  /// The app back in front, as a tap on its icon brings it.
  Future<HostStep> front() => _now('front', const {});

  Future<HostStep> _now(String what, Map<String, Object> body) async {
    final response = await http.post(
      url.resolve('/$what'),
      body: jsonEncode(body),
    );
    final step = jsonDecode(response.body) as Map<String, Object?>;
    if (step['step'] == null) {
      throw StateError('POST /$what: ${response.statusCode} ${response.body}');
    }
    return HostStep(
      step['step']! as String,
      DateTime.fromMillisecondsSinceEpoch(step['at']! as int),
      step['ok']! as bool,
      step['detail']! as String,
    );
  }

  /// The steps of trip or drop [id], once it is over.
  Future<List<HostStep>> steps(int id) async {
    for (var i = 0; i < 200; i++) {
      final response = await http.get(url.resolve('/trips/$id'));
      final trip = jsonDecode(response.body) as Map<String, Object?>;
      if (trip['done'] == true) {
        return [
          for (final step in trip['steps']! as List)
            HostStep(
              (step as Map)['step'] as String,
              DateTime.fromMillisecondsSinceEpoch(step['at'] as int),
              step['ok'] as bool,
              step['detail'] as String,
            ),
        ];
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw StateError('trip $id did not end within 50 s');
  }
}
