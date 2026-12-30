import 'dart:async';
import 'dart:typed_data';

/// Web/stub fallback: gzip request compression is unavailable without
/// `dart:io`, so requests are sent uncompressed.
FutureOr<Uint8List?> gzipCompress(Uint8List bytes) => null;
