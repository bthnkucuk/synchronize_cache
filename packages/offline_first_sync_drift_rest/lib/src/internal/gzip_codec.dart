import 'dart:async';
import 'dart:typed_data';

import 'package:offline_first_sync_drift_rest/src/internal/gzip_codec_stub.dart'
    if (dart.library.io) 'package:offline_first_sync_drift_rest/src/internal/gzip_codec_io.dart'
    as impl;

/// Compresses [bytes] with gzip, or returns `null` on platforms without
/// `dart:io` (such as JS/Web).
///
/// Payloads of at least 32 KiB are compressed in a background isolate so
/// large sync batches do not stall the calling isolate.
FutureOr<Uint8List?> gzipCompress(Uint8List bytes) => impl.gzipCompress(bytes);
