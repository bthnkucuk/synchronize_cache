import 'package:http/http.dart' as http;

/// One request a [RecordingClient] saw answered.
typedef RecordedResponse = ({String method, Uri url, int status});

/// An [http.Client] that records every request it sends.
///
/// [maxRequests] is a safety valve for scenarios that may trigger a runaway
/// request loop: once exceeded, further requests fail locally instead of
/// hammering the backend forever.
class RecordingClient extends http.BaseClient {
  /// [inner] is what the requests go through — a test's backend in
  /// memory; without one, a client of its own, closed by [close].
  new({this.maxRequests, http.Client? inner})
    : _inner = inner ?? http.Client(),
      _ownsInner = inner == null;

  final int? maxRequests;
  final http.Client _inner;
  final bool _ownsInner;

  /// Every request sent so far, in order.
  final List<http.BaseRequest> requests = [];

  /// When each of [requests] was sent, counted from the moment this client
  /// was made.
  final List<Duration> sentAt = [];

  final Stopwatch _clock = Stopwatch()..start();

  /// The status the server answered each request with, in the order the
  /// answers arrived. A request that never got one is not here.
  final List<RecordedResponse> responses = [];

  /// Whether [maxRequests] was exceeded at least once.
  bool guardTripped = false;

  /// Number of recorded requests with [method] whose path ends in [pathSuffix].
  int count(String method, String pathSuffix) => requests
      .where((r) => r.method == method && r.url.path.endsWith(pathSuffix))
      .length;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    sentAt.add(_clock.elapsed);
    final limit = maxRequests;
    if (limit != null && requests.length > limit) {
      guardTripped = true;
      throw StateError('scenario guard: more than $limit requests');
    }
    final response = await _inner.send(request);
    responses.add((
      method: request.method,
      url: request.url,
      status: response.statusCode,
    ));
    return response;
  }

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
