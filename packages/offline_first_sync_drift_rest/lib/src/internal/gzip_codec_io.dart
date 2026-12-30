import 'dart:async';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:typed_data';

/// Payloads at or above this size are offloaded to [Isolate.run] so large sync
/// batches do not block the calling isolate.
const int _isolateThresholdBytes = 32 * 1024;

Uint8List _encodeSync(Uint8List bytes) {
  final encoded = gzip.encode(bytes);
  return encoded is Uint8List ? encoded : Uint8List.fromList(encoded);
}

/// Compresses [bytes] using gzip, offloading large payloads (`>= 32 KiB`) to
/// [Isolate.run].
FutureOr<Uint8List?> gzipCompress(Uint8List bytes) =>
    bytes.length >= _isolateThresholdBytes
    ? Isolate.run(() => _encodeSync(bytes))
    : _encodeSync(bytes);
