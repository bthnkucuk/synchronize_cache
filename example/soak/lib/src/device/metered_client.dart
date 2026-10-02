import 'dart:async';

import 'package:http/http.dart' as http;

/// What went over the wire, counted: requests by method and by the first
/// segment of their path (`GET todos`, `PUT todos`, `POST batch`), answers
/// by status, bytes each way, and how long each request took.
final class WireCounters {
  final Map<String, int> requests = {};
  final Map<String, int> statuses = {};
  final Map<String, int> failures = {};
  int bytesOut = 0;
  int bytesIn = 0;
  int inFlight = 0;
  int maxInFlight = 0;

  /// Milliseconds of every request since the last [takeLatencies], by
  /// `METHOD kind` — what the samples carry.
  final Map<String, List<int>> _latencies = {};

  /// The same since the last [takeStepLatencies], while [measuringStep] —
  /// what a measured step of a mission reports, whatever the samples took
  /// meanwhile.
  final Map<String, List<int>> _stepLatencies = {};

  /// Whether a step of a mission is being measured: only then are the
  /// latencies kept for [takeStepLatencies] too (a soak never takes them).
  bool measuringStep = false;

  int get total => requests.values.fold(0, (sum, n) => sum + n);

  void _record(String what, int ms) {
    (_latencies[what] ??= []).add(ms);
    if (measuringStep) (_stepLatencies[what] ??= []).add(ms);
  }

  /// The latencies gathered since the last call, and forgets them.
  Map<String, List<int>> takeLatencies() => _take(_latencies);

  /// The latencies of the step gathered since the last call, and forgets
  /// them.
  Map<String, List<int>> takeStepLatencies() => _take(_stepLatencies);

  static Map<String, List<int>> _take(Map<String, List<int>> from) {
    final taken = {
      for (final MapEntry(:key, :value) in from.entries) key: [...value],
    };
    from.clear();
    return taken;
  }

  Map<String, Object?> toJson() => {
    'requests': {...requests},
    'statuses': {...statuses},
    'failures': {...failures},
    'bytesOut': bytesOut,
    'bytesIn': bytesIn,
    'maxInFlight': maxInFlight,
  };
}

/// An [http.Client] that counts what goes through it ([counters]) and stamps
/// every request with the device it comes from (`X-Device-Id`), as the demo
/// app does: the server keeps it as the record's `device_id`, and its wakes
/// name the device that wrote.
final class MeteredClient extends http.BaseClient {
  new({required this.device, http.Client? inner})
    : _inner = inner ?? http.Client();

  final String device;
  final http.Client _inner;
  final WireCounters counters = WireCounters();

  /// Set while the device plays offline: every request fails as a refused
  /// connection would, before anything is sent.
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final segments = request.url.pathSegments;
    final what = '${request.method} ${segments.isEmpty ? '/' : segments.first}';
    counters.requests[what] = (counters.requests[what] ?? 0) + 1;
    if (offline) {
      counters.failures['offline'] = (counters.failures['offline'] ?? 0) + 1;
      throw http.ClientException('offline (soak)', request.url);
    }
    request.headers['X-Device-Id'] = device;
    counters.bytesOut += request.contentLength ?? 0;
    counters.inFlight++;
    if (counters.inFlight > counters.maxInFlight) {
      counters.maxInFlight = counters.inFlight;
    }
    final watch = Stopwatch()..start();
    var done = false;
    void finish() {
      if (done) return;
      done = true;
      counters.inFlight--;
      counters._record(what, watch.elapsedMilliseconds);
    }

    try {
      final response = await _inner.send(request);
      final status = '${response.statusCode}';
      counters.statuses[status] = (counters.statuses[status] ?? 0) + 1;
      return http.StreamedResponse(
        response.stream.transform(
          StreamTransformer<List<int>, List<int>>.fromHandlers(
            handleData: (chunk, sink) {
              counters.bytesIn += chunk.length;
              sink.add(chunk);
            },
            handleError: (error, stackTrace, sink) {
              finish();
              sink.addError(error, stackTrace);
            },
            handleDone: (sink) {
              finish();
              sink.close();
            },
          ),
        ),
        response.statusCode,
        contentLength: response.contentLength,
        request: response.request,
        headers: response.headers,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase,
      );
    } on Object catch (error) {
      finish();
      final kind = error.runtimeType.toString();
      counters.failures[kind] = (counters.failures[kind] ?? 0) + 1;
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}
