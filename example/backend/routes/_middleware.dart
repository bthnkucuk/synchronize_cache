import 'package:dart_frog/dart_frog.dart';
import 'package:demo_backend/auth/authentication.dart';
import 'package:demo_backend/auth/demo_hooks.dart';
import 'package:demo_backend/auth/user_directory.dart';
import 'package:demo_backend/repositories/attachment_store.dart';
import 'package:demo_backend/repositories/case_record_repository.dart';
import 'package:demo_backend/repositories/note_repository.dart';
import 'package:demo_backend/repositories/todo_repository.dart';
import 'package:demo_backend/services/change_hub.dart';
import 'package:demo_backend/services/simulation_service.dart';
import 'package:demo_backend/services/socket_io_feed.dart';
import 'package:demo_backend/utils/body_limit.dart';

/// The kinds that take part in sync. The simulated write failures are
/// scoped to these paths, so `/health`, `/reset`, `/ws` and `/socket_io` are
/// never failed by an armed experiment.
const _syncKinds = {'todos', 'notes', ...caseKinds};

// The live feed in socket.io's shape (`/socket_io/`), beside `/ws`'s: the
// hub tells it of every change it announces.
final _socketIoFeed = SocketIoFeed();
final _changeHub = ChangeHub(alsoTell: [_socketIoFeed.recordChanged]);

// Who signed in, and with which token. In memory like the records, so a
// restart signs everybody out and the apps sign in again on their next 401.
final _users = UserDirectory();

// Every write that changes a record wakes the connected apps. Wiring it here,
// once, means the `/simulate/*` endpoints broadcast too — they go through the
// same repositories as a client push.
final _todoRepository = TodoRepository(onChanged: _changeHub.recordChanged);
final _noteRepository = NoteRepository(onChanged: _changeHub.recordChanged);
// The kinds of the conflict-strategy cases: one generic store per kind.
final _caseRecords = CaseRecords(onChanged: _changeHub.recordChanged);
// The attachment texts live beside the records, not inside them: a note
// carries only the URL of its attachment (see `routes/attachments/[id].dart`).
final _attachmentStore = AttachmentStore();
final _simulationService = SimulationService(
  _todoRepository,
  _noteRepository,
  _attachmentStore,
  _caseRecords,
);

/// Whether `/reset` and `/simulate/*` are answered: by `dart_frog dev` and
/// the tests, not by a build, unless `DEMO_HOOKS` says (`demoHooksEnabled`).
final _hooksEnabled = demoHooksEnabled();

/// The chain, outermost last: the providers, CORS (so a preflight never
/// needs a token and a `401` still carries the CORS headers), the limit on
/// request bodies (`bodyLimit`), the test hooks' `404` where they are off,
/// then the sign-in check, and only behind it the armed simulations — a
/// request that is refused for its token consumes no delay and no simulated
/// failure, and one that gets through consumes only what its own user
/// armed.
Handler middleware(Handler handler) {
  return handler
      .use(_writeSimulationMiddleware())
      .use(_delayMiddleware())
      .use(authentication(_users))
      .use(demoHooks(enabled: _hooksEnabled))
      .use(bodyLimit())
      .use(_corsMiddleware())
      .use(_requestLogger())
      .use(provider<UserDirectory>((_) => _users))
      .use(provider<TodoRepository>((_) => _todoRepository))
      .use(provider<NoteRepository>((_) => _noteRepository))
      .use(provider<CaseRecords>((_) => _caseRecords))
      .use(provider<AttachmentStore>((_) => _attachmentStore))
      .use(provider<ChangeHub>((_) => _changeHub))
      .use(provider<SocketIoFeed>((_) => _socketIoFeed))
      .use(provider<SimulationService>((_) => _simulationService));
}

/// Applies the artificial latency armed via `POST /simulate/delay` — the
/// caller's own, so one user's slow server is nobody else's.
///
/// Sits inside the CORS middleware so preflight requests are never delayed.
/// Only the paths of a [DelayTarget] are: `/todos`, `/notes` and `/health`,
/// and the downloads from `/attachments`. `/health` is deliberately
/// included — "the server answers, but far too slowly" is exactly what the
/// health probe before a sync run has to survive — and it is the caller's
/// because the probe carries the user's token like every sync request. A
/// probe without a token (a `curl`) belongs to nobody and is never delayed.
///
/// `/ws` and `/socket_io` are skipped — an armed delay is meant for one API
/// call, and eating it with a socket handshake that happens to reconnect at
/// the same moment would make the experiment unrepeatable.
///
/// `/attachments` has a [DelayTarget] of its own, so a delay armed the old
/// way (no `target`) never slows a download, and one armed with
/// `{"target": "attachments"}` slows nothing else.
Middleware _delayMiddleware() {
  return (handler) {
    return (context) async {
      final target = DelayTarget.ofPath(context.request.uri.path);
      final caller = context.read<AuthenticatedUser?>();
      if (target != null && caller != null) {
        final delay = _simulationService.takeDelay(target, user: caller.id);
        if (delay > Duration.zero) {
          await Future<void>.delayed(delay);
        }
      }
      return handler(context);
    };
  };
}

/// Answers writes with the `429` armed via `POST /simulate/throttle`, the
/// failure armed via `POST /simulate/fail_writes`, or the bare `409` armed
/// via `POST /simulate/bare_conflict` — all the caller's own. A
/// `POST /batch` answers its operations one by one itself (`batch`).
Middleware _writeSimulationMiddleware() {
  const writes = {HttpMethod.put, HttpMethod.post, HttpMethod.delete};
  return (handler) {
    return (context) async {
      final request = context.request;
      if (writes.contains(request.method) &&
          _syncKinds.contains(_kindOf(request))) {
        // A write to a sync kind got past the sign-in check: its user is
        // known.
        final user = context.read<AuthenticatedUser>().id;
        // Armed via `POST /simulate/throttle`: slow down, for this long.
        final wait = _simulationService.takeThrottle(
          user: user,
          kinds: {?_kindOf(request)},
        );
        if (wait != null) {
          return Response.json(
            statusCode: 429,
            headers: {'Retry-After': '$wait'},
            body: {'error': 'Too many requests: try again in $wait s'},
          );
        }
        // `fail_writes` can name a single record; the id is the second path
        // segment (`PUT /todos/{id}`), which is what the sync client uses
        // for every upsert and delete.
        final status = _simulationService.takeWriteFailure(
          user: user,
          entityId: _entityIdOf(request),
        );
        if (status != null) {
          return Response.json(
            statusCode: status,
            body: {'error': 'simulated $status'},
          );
        }
        if (_simulationService.takeBareConflict(user: user)) {
          return Response.json(statusCode: 409, body: {'error': 'conflict'});
        }
      }
      return handler(context);
    };
  };
}

/// `todos` for `/todos` and `/todos/{id}`, `null` for everything else.
String? _kindOf(Request request) {
  final segments = request.uri.pathSegments;
  return segments.isEmpty ? null : segments.first;
}

/// The `{id}` of `/{kind}/{id}`, or `null` for a collection request.
String? _entityIdOf(Request request) {
  final segments = request.uri.pathSegments;
  return segments.length > 1 ? segments[1] : null;
}

Middleware _corsMiddleware() {
  return (handler) {
    return (context) async {
      // Handle preflight requests
      if (context.request.method == HttpMethod.options) {
        return Response(statusCode: 204, headers: _corsHeaders);
      }

      final response = await handler(context);
      return response.copyWith(headers: {...response.headers, ..._corsHeaders});
    };
  };
}

// TODO: Restrict 'Access-Control-Allow-Origin' to specific domains in production
const _corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  // RestTransport always sends Authorization (If-Match once versions are
  // used, and If-None-Match: * with a creation); without them here every
  // browser request fails its CORS preflight.
  'Access-Control-Allow-Headers':
      'Origin, Content-Type, Accept, Authorization, If-Match, If-None-Match, '
      'X-Idempotency-Key, X-Force-Update, X-Force-Delete, X-Base-Updated-At, '
      // The device a request comes from, which the server keeps as the
      // record's `device_id` (`deviceOf`).
      'X-Device-Id',
  // A browser hands a cross-origin response's headers to the page only
  // when they are listed here: the transport reads `Retry-After`, the `Date`
  // a Retry-After date is measured from, and a record's `ETag`
  // (docs/backend-transport.md, "Automatic Retries").
  'Access-Control-Expose-Headers': 'X-Next-Page-Token, Retry-After, Date, ETag',
};

Middleware _requestLogger() {
  return (handler) {
    return (context) async {
      // Note: In production, use structured logging instead of print
      // print() is disabled to avoid exposing request paths in production logs
      // Enable for local development only:
      // print('[${context.request.method.value}] ${context.request.uri.path}');
      return handler(context);
    };
  };
}
