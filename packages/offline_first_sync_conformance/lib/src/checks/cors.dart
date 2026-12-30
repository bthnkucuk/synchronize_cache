import 'dart:convert';

import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/checks/support.dart';
import 'package:offline_first_sync_conformance/src/checks/timestamps.dart';
import 'package:offline_first_sync_conformance/src/context.dart';
import 'package:offline_first_sync_conformance/src/fixtures.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// `cors.*`, `retry-after`, `if-match`: what a browser client needs, the
/// wait a server asks for, and HTTP preconditions.
const corsChecks = <Check>[
  Check(
    id: 'cors.preflight',
    group: 'cors',
    layer: Layer.http,
    title: 'The preflight allows the methods and the client\'s headers',
    contract:
        'The requests carry `Authorization`, `Content-Type`, '
        '`X-Idempotency-Key`, `X-Force-Update`, `X-Force-Delete` and '
        '`If-None-Match`, plus `If-Match` with `sendIfMatch: true` and any '
        'header your own `client` adds (an `X-Device-Id`, say); '
        '`Access-Control-Allow-Headers` has to allow them.',
    section: 'Automatic Retries — Server Recommendations',
    why:
        'A browser sends nothing whose preflight it was refused: every sync '
        'request of a web app on another origin fails as if offline.',
    tier: Tier.browsers,
    run: _preflight,
  ),
  Check(
    id: 'cors.expose',
    group: 'cors',
    layer: Layer.http,
    title: 'Retry-After, Date and ETag are exposed',
    contract:
        'In a browser the client can read `Retry-After`, `Date` and `ETag` '
        'only when your server lists them in `Access-Control-Expose-Headers`.',
    section: 'Automatic Retries — Server Recommendations',
    why:
        'A web client cannot see the wait a 429 asks for (it retries on its '
        'own backoff), the server\'s clock a Retry-After date is measured '
        'from, nor a record\'s ETag.',
    tier: Tier.browsers,
    run: _expose,
  ),
  Check(
    id: 'cors.errors',
    group: 'cors',
    layer: Layer.http,
    title: 'A 401 and a 409 carry the CORS headers too',
    contract:
        '**401:** the request is sent once more with the credentials '
        '`refreshToken` returns — a browser hands the app a `401`, or a '
        '`409` and its record, only with `Access-Control-Allow-Origin`.',
    section: 'Status Codes',
    why:
        'Without the headers a browser reports the 401 as a network error: '
        'the web app never renews its sign-in and retries with the same '
        'token; a 409 never reaches conflict resolution.',
    tier: Tier.browsers,
    run: _errors,
  ),
  Check(
    id: 'retry-after',
    group: 'retry-after',
    layer: Layer.http,
    title: 'A 429 or 503 says Retry-After in a form the client reads',
    contract:
        'If the server returns `Retry-After` on a `429` or a `5xx`, the '
        'transport does not send that request again before then. … The '
        'transport reads both forms RFC 9110 allows: seconds '
        '(`Retry-After: 30`) and a date in the IMF-fixdate form.',
    section: 'Automatic Retries',
    why:
        'Without a Retry-After the client can read, it retries on its own '
        'backoff — 1 s, 2 s, 4 s … — whatever the server needs.',
    tier: Tier.browsers,
    run: _retryAfter,
  ),
  Check(
    id: 'if-match',
    group: 'if-match',
    layer: Layer.http,
    title: 'If-Match / 412 / 428: checked and taken in the client\'s form',
    contract:
        '`412 Precondition Failed` and `428 Precondition Required` are read '
        'like a `409` … With `RestTransport(sendIfMatch: true)` a write that '
        'has a base version sends it as `If-Match: '
        '"2026-01-02T03:04:05.006Z"` — the `_baseUpdatedAt` value as a strong '
        'entity tag.',
    section: 'Status Codes',
    why:
        'A server whose entity tags look different answers every write of a '
        'sendIfMatch client 412: each one a conflict.',
    tier: Tier.optional,
    run: _ifMatch,
  ),
];

/// The origin the kit's browser-like requests come from.
const _origin = 'https://conformance.invalid';

/// The headers RestTransport always sends on a write, and those it sends
/// when asked.
const _alwaysSent = [
  'Authorization',
  'Content-Type',
  'X-Idempotency-Key',
  'X-Force-Update',
  'X-Force-Delete',
  'If-None-Match',
];
const _sometimesSent = ['If-Match', 'X-Device-Id'];

bool _hasCors(Exchange exchange) => exchange.responseHeaders.keys.any(
  (name) => name.startsWith('access-control-'),
);

/// The comma-separated tokens of header [name], in lower case.
Set<String> _tokens(Exchange exchange, String name) => {
  for (final token in (exchange.header(name) ?? '').split(','))
    if (token.trim().isNotEmpty) token.trim().toLowerCase(),
};

String _noCors(Exchange exchange) =>
    'The server sends no CORS headers (${exchange.requestLine} with an '
    'Origin answered ${exchange.status} without any Access-Control-*): a '
    'browser app on another origin cannot use it. Only a matter for web '
    'clients.';

Future<Verdict> _preflight(CheckContext ctx) async {
  final wire = ctx.wire;
  final preflight = await wire.send(
    'OPTIONS',
    wire.entity('${ctx.fixtures.prefix}preflight'),
    headers: {
      'Origin': _origin,
      'Access-Control-Request-Method': 'PUT',
      'Access-Control-Request-Headers': [
        ..._alwaysSent,
        ..._sometimesSent,
      ].map((h) => h.toLowerCase()).join(','),
    },
  );
  if (!_hasCors(preflight)) return Verdict.skip(_noCors(preflight));
  final wrong = <String>[];
  if (!preflight.ok) {
    wrong.add('the preflight answered ${preflight.status}, not a 2xx');
  }
  final origin = preflight.header('access-control-allow-origin');
  if (origin != '*' && origin != _origin) {
    wrong.add('Access-Control-Allow-Origin is ${jsonEncode(origin)}');
  }
  final methods = _tokens(preflight, 'access-control-allow-methods');
  final missingMethods = [
    for (final method in const ['GET', 'PUT', 'DELETE', 'POST'])
      if (!methods.contains(method.toLowerCase()) && !methods.contains('*'))
        method,
  ];
  if (missingMethods.isNotEmpty) {
    wrong.add(
      'Access-Control-Allow-Methods (${preflight.header('access-control-allow-methods')}) '
      'lacks ${missingMethods.join(', ')}',
    );
  }
  final allowed = _tokens(preflight, 'access-control-allow-headers');
  // `*` allows every header but Authorization, which a browser wants named.
  bool allows(String header) =>
      allowed.contains(header.toLowerCase()) ||
      (allowed.contains('*') && header != 'Authorization');
  final missing = [
    for (final header in _alwaysSent)
      if (!allows(header)) header,
  ];
  final missingSometimes = [
    for (final header in _sometimesSent)
      if (!allows(header)) header,
  ];
  if (missing.isNotEmpty) {
    wrong.add(
      'Access-Control-Allow-Headers '
      '(${jsonEncode(preflight.header('access-control-allow-headers'))}) lacks '
      '${missing.join(', ')}'
      '${missing.contains('Authorization') && allowed.contains('*') ? ' — "*" '
                'does not cover Authorization' : ''}',
    );
  }
  final also = missingSometimes.isEmpty
      ? ''
      : ' Not allowed: ${missingSometimes.join(', ')} — '
            '${missingSometimes.contains('If-Match') ? 'RestTransport(sendIfMatch: true) ' : ''}'
            '${missingSometimes.length == 2 ? 'and ' : ''}'
            '${missingSometimes.contains('X-Device-Id') ? 'an X-Device-Id header ' : ''}'
            'would fail in a browser.';
  if (wrong.isNotEmpty) {
    return Verdict.fail('${wrong.join('; ')}.$also', decisive: preflight);
  }
  return Verdict.pass(
    'OPTIONS with an Origin answered ${preflight.status}: the origin, GET '
    'PUT DELETE POST, and ${_alwaysSent.join(', ')} allowed.$also',
    decisive: preflight,
  );
}

Future<Verdict> _expose(CheckContext ctx) async {
  final wire = ctx.wire;
  final pull = await wire.send(
    'GET',
    wire.collection({
      'updatedSince': epoch,
      'limit': '1',
      'includeDeleted': 'true',
    }),
    headers: {...wire.headers(), 'Origin': _origin},
  );
  if (!_hasCors(pull)) return Verdict.skip(_noCors(pull));
  final exposed = _tokens(pull, 'access-control-expose-headers');
  final missing = [
    for (final header in const ['Retry-After', 'Date', 'ETag'])
      if (!exposed.contains(header.toLowerCase()) && !exposed.contains('*'))
        header,
  ];
  final origin = pull.header('access-control-allow-origin');
  final wrong = [
    if (origin != '*' && origin != _origin)
      'Access-Control-Allow-Origin is ${jsonEncode(origin)}',
    if (missing.isNotEmpty)
      'Access-Control-Expose-Headers '
          '(${jsonEncode(pull.header('access-control-expose-headers'))}) lacks '
          '${missing.join(', ')}',
  ];
  if (wrong.isNotEmpty) {
    return Verdict.fail('${wrong.join('; ')}.', decisive: pull);
  }
  return Verdict.pass(
    'A pull with an Origin: Access-Control-Expose-Headers '
    '${jsonEncode(pull.header('access-control-expose-headers'))} — '
    'Retry-After, Date and ETag readable.',
    decisive: pull,
  );
}

Future<Verdict> _errors(CheckContext ctx) async {
  final wire = ctx.wire;
  final unauthorized = await wire.send(
    'GET',
    wire.collection({
      'updatedSince': epoch,
      'limit': '1',
      'includeDeleted': 'true',
    }),
    headers: {
      ...wire.headers(
        authorizationOverride: 'Bearer ${ctx.fixtures.prefix}not-a-token',
      ),
      'Origin': _origin,
    },
  );
  final first = await ctx.fixtures.create('cors-conflict');
  final current = await newer(ctx, first);
  final conflict = await wire.send(
    'PUT',
    wire.entity(first.id),
    headers: {
      ...wire.headers(),
      'Origin': _origin,
      'X-Idempotency-Key': ctx.fixtures.key(),
    },
    body: jsonEncode({
      'id': first.id,
      ...ctx.fixtures.body(),
      '_baseUpdatedAt': first.base,
    }),
  );
  final success = await wire.send(
    'GET',
    wire.collection({
      'updatedSince': current.base,
      'limit': '1',
      'includeDeleted': 'true',
    }),
    headers: {...wire.headers(), 'Origin': _origin},
  );
  if (!_hasCors(success) && !_hasCors(unauthorized) && !_hasCors(conflict)) {
    return Verdict.skip(_noCors(success));
  }
  final wrong = <String>[];
  Exchange? decisive;
  if (unauthorized.status != 401) {
    wrong.add(
      '(an unknown token answered ${unauthorized.status}: see auth.401)',
    );
  } else if (unauthorized.header('access-control-allow-origin') == null) {
    decisive = unauthorized;
    wrong.add('the 401 carries no Access-Control-Allow-Origin');
  }
  if (conflictStatuses.contains(conflict.status) &&
      conflict.header('access-control-allow-origin') == null) {
    decisive ??= conflict;
    wrong.add('the ${conflict.status} carries no Access-Control-Allow-Origin');
  }
  if (decisive == null) {
    return Verdict.pass(
      'With an Origin, the 401 of an unknown token'
      '${conflictStatuses.contains(conflict.status) ? ' and the ${conflict.status} of a stale write' : ''} '
      'carry Access-Control-Allow-Origin, as a 200 does.',
      decisive: unauthorized,
    );
  }
  return Verdict.fail('${wrong.join('; ')}.', decisive: decisive);
}

Future<Verdict> _retryAfter(CheckContext ctx) async {
  final hook = ctx.options.throttle;
  if (hook == null) {
    return const Verdict.skip(
      'No way to provoke a 429 or a 503 was named. Name the server\'s own with '
      '--throttle \'<METHOD> <path> [json]\' — the demo backend\'s: --throttle '
      '\'POST /simulate/throttle {"requests":1,"retryAfter":1}\' (its next write '
      'answers 429 with Retry-After: 1).',
    );
  }
  final version = await ctx.fixtures.create('retry-after');
  final wire = ctx.wire;
  final path = hook.path.startsWith('/') ? hook.path.substring(1) : hook.path;
  final armed = await wire.send(
    hook.method,
    wire.path(path),
    headers: wire.headers(),
    body: hook.body,
  );
  if (!armed.ok) {
    return Verdict.skip(
      'The throttle request ($hook) answered ${armed.statusLine}: nothing to '
      'check.',
      decisive: armed,
    );
  }
  final body = {
    'id': version.id,
    ...ctx.fixtures.body(),
    '_baseUpdatedAt': version.base,
  };
  final key = ctx.fixtures.key();
  final throttled = await wire.send(
    'PUT',
    wire.entity(version.id),
    headers: {
      ...wire.headers(),
      'Origin': _origin,
      'X-Idempotency-Key': key,
      'X-Device-Id': ctx.options.device,
    },
    body: jsonEncode(body),
  );
  final status = throttled.status;
  if (status != 429 && status != 503) {
    return Verdict.skip(
      'After the throttle request ($hook), the next write answered '
      '${throttled.statusLine} — not a 429 or a 503: nothing to check.',
      decisive: throttled,
    );
  }
  final value = throttled.header('retry-after');
  if (value == null) {
    return Verdict.fail(
      'The $status says no Retry-After: the client retries on its own '
      'backoff.',
      decisive: throttled,
    );
  }
  Duration? wait;
  String form;
  final seconds = int.tryParse(value.trim());
  if (seconds != null) {
    wait = Duration(seconds: seconds < 0 ? 0 : seconds);
    form = 'seconds';
  } else {
    final until = httpDate(value);
    if (until == null) {
      return Verdict.fail(
        'The $status says Retry-After: ${jsonEncode(value)} — neither seconds '
        'nor an IMF-fixdate: the client falls back to its backoff.',
        decisive: throttled,
      );
    }
    final now =
        httpDate(throttled.header('date') ?? '') ?? DateTime.now().toUtc();
    wait = until.difference(now);
    if (wait.isNegative) wait = Duration.zero;
    form =
        'an IMF-fixdate, measured from '
        '${throttled.header('date') == null ? 'the device\'s clock (no Date header)' : 'the answer\'s Date'}';
  }
  final exposed = _tokens(throttled, 'access-control-expose-headers');
  final browser =
      _hasCors(throttled) &&
          !exposed.contains('retry-after') &&
          !exposed.contains('*')
      ? ' (A browser cannot read it: see cors.expose.)'
      : '';
  if (wait > const Duration(seconds: 5)) {
    return Verdict.pass(
      'The write after the throttle request answered $status with '
      'Retry-After: $value ($form: ${wait.inSeconds} s). Not waited out '
      'here.$browser',
      decisive: throttled,
    );
  }
  await Future<void>.delayed(wait);
  final again = await wire.put(version.id, body, key: key);
  if (!again.ok) {
    return Verdict.fail(
      'The $status asked to wait $value ($form); sent again after that, with '
      'the same key, the write answered ${again.statusLine}.',
      decisive: again,
    );
  }
  return Verdict.pass(
    'The write after the throttle request answered $status with Retry-After: '
    '$value ($form); sent again ${wait.inMilliseconds} ms later with the same '
    'key it answered ${again.status}.$browser',
    decisive: throttled,
  );
}

Future<Verdict> _ifMatch(CheckContext ctx) async {
  final fixtures = ctx.fixtures;
  final first = await fixtures.create('if-match');
  final current = await newer(ctx, first);
  final fresh = await ctx.wire.put(
    first.id,
    {'id': first.id, ...fixtures.body(), '_baseUpdatedAt': current.base},
    key: fixtures.key(),
    ifMatch: '"${current.base}"',
  );
  if (!fresh.ok) {
    if (conflictStatuses.contains(fresh.status)) {
      ctx.advise(
        'RestTransport(sendIfMatch: false), the default: the server refuses '
        'the client\'s If-Match.',
      );
    }
    return Verdict.fail(
      'A write based on the current version, with If-Match: '
      '"${current.base}" as RestTransport(sendIfMatch: true) sends it, '
      'answered ${fresh.statusLine}: every write of such a client would be a '
      'conflict.',
      decisive: fresh,
    );
  }
  final latest =
      Version.from(fresh, id: first.id) ??
      (throw SetupFailure('the write answered ${fresh.statusLine}', fresh));
  final stale = await ctx.wire.put(
    first.id,
    {'id': first.id, ...fixtures.body(), '_baseUpdatedAt': latest.base},
    key: fixtures.key(),
    ifMatch: '"${first.base}"',
  );
  if (stale.ok) {
    ctx.advise(
      'RestTransport(sendIfMatch: false), the default: the server does not '
      'check If-Match.',
    );
    return Verdict.skip(
      'The server does not check If-Match: a write with a stale one '
      '("${first.base}") and the current version in its body answered '
      '${stale.status}. Keep RestTransport(sendIfMatch: false), the default; '
      'the body\'s _baseUpdatedAt decides.',
      decisive: stale,
    );
  }
  final conflict = conflictOf(stale);
  if (!conflictStatuses.contains(stale.status)) {
    return Verdict.fail(
      'A write with a stale If-Match answered ${stale.statusLine}, not 412.',
      decisive: stale,
    );
  }
  if (conflict.record == null) {
    return Verdict.fail(
      'A write with a stale If-Match answered ${stale.status} without the '
      'record: an error of the operation, counted.',
      decisive: stale,
    );
  }
  return Verdict.pass(
    'The server checks If-Match: the client\'s form ("${current.base}") was '
    'taken, a stale one answered ${stale.status} with the record. '
    'RestTransport(sendIfMatch: true) works with it.',
    decisive: stale,
  );
}
