import 'dart:async';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';

/// The largest request body this server reads: 16 MiB — above the 5 MB note
/// the demo's lab sends whole (P37, `docs/cases.md`) with room for the JSON
/// around it, and far below what a runaway client sends.
///
/// Without a bound a route read whatever it was sent: one `PUT /tags/{id}`
/// with a 300 MB body took the server from 673 MB to 1.79 GB, and the record
/// was kept and served back on every pull (security pass, 2026-10-02).
const maxRequestBytes = 16 * 1024 * 1024;

/// A request body that went on past the limit, where no `Content-Length`
/// said so beforehand: reading it fails with this, and a route answers the
/// unreadable body as it answers any (`400`).
final class RequestTooLarge implements Exception {
  const RequestTooLarge(this.limit);

  final int limit;

  @override
  String toString() => 'RequestTooLarge: the body is over $limit bytes';
}

/// Refuses request bodies larger than [limit]: `413` when the
/// `Content-Length` says so, and a body that is not done by then fails to
/// read ([RequestTooLarge]) — routes read bodies whole.
///
/// A `GET`, a `HEAD`, an `OPTIONS` and a `DELETE` are passed on untouched:
/// they carry no body here, and the feeds' upgrades are `GET`s.
Middleware bodyLimit({int limit = maxRequestBytes}) {
  final capped = fromShelfMiddleware(
    (inner) =>
        (request) =>
            inner(request.change(body: _capped(request.read(), limit))),
  );
  return (handler) {
    final reading = capped(handler);
    return (context) {
      final request = context.request;
      if (!_hasBody(request.method)) return handler(context);
      final declared = int.tryParse(request.headers['content-length'] ?? '');
      if (declared != null && declared > limit) {
        return Response.json(
          statusCode: HttpStatus.requestEntityTooLarge,
          body: {'error': 'The body is over $limit bytes'},
        );
      }
      return reading(context);
    };
  };
}

bool _hasBody(HttpMethod method) =>
    method == HttpMethod.post ||
    method == HttpMethod.put ||
    method == HttpMethod.patch;

Stream<List<int>> _capped(Stream<List<int>> body, int limit) async* {
  var read = 0;
  await for (final part in body) {
    read += part.length;
    if (read > limit) throw RequestTooLarge(limit);
    yield part;
  }
}
