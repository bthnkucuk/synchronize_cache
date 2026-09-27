import 'dart:async';
import 'dart:convert';

import 'package:docs_example/database/database.dart';
import 'package:http/http.dart' as http;

/// How long one attachment download may take before it counts as a stall.
///
/// Short on purpose: the engine retries, and a download that hangs holds one
/// of its `contentConcurrency` slots all the while.
const attachmentTimeout = Duration(seconds: 10);

/// A note's attachment could not be downloaded; [status] is what the server
/// answered, so [isTransientAttachmentFailure] can tell "not there yet" from
/// "never".
final class const AttachmentUnavailable(
  /// The note whose attachment was asked for.
  final String noteId,

  /// The status the server answered with.
  final int status,
) implements Exception {
  @override
  String toString() =>
      'AttachmentUnavailable(note $noteId, HTTP $status). The note stays '
      'searchable by its title; only the attachment text is missing.';
}

/// The text behind [note]'s `attachmentUrl` — the `content` callback of the
/// `notes` kind.
///
/// Notes sync the *address* of their attachment only, so this is where the
/// search engine leaves the database and waits for a server. Nothing is
/// swallowed: the engine has to see why a download failed to decide between
/// "try again later, for free" and "this document is broken" — which
/// [isTransientAttachmentFailure] decides.
///
/// A note without an attachment has no content: an empty string, not an
/// error — there is nothing to wait for.
Future<String> attachmentText(
  Note note, {
  required http.Client client,
  Duration timeout = attachmentTimeout,
}) async {
  final url = note.attachmentUrl;
  if (url == null || url.isEmpty) return '';

  final response = await client.get(Uri.parse(url)).timeout(timeout);
  if (response.statusCode != 200) {
    throw AttachmentUnavailable(note.id, response.statusCode);
  }
  // Decoded from the bytes rather than read from `response.body`: without a
  // charset in the Content-Type — a proxy that rewrites the header is enough
  // — `http` falls back to latin-1, and `şehir` would be indexed mangled.
  return utf8.decode(response.bodyBytes);
}

/// Whether [error] from [attachmentText] deserves another attempt without
/// spending one of `SearchConfig.maxTryCount` — `SearchConfig.isTransient`.
///
/// Everything about an attachment download that is somebody else's fault:
/// - no connection, a reset socket, a request that timed out;
/// - `5xx` and `429`: the server is down or asks to slow down;
/// - `404`: the address is in the note, but the document is not there *yet*
///   — another device writes `attachment_url` the moment an upload starts.
///   The engine still stops asking after `SearchConfig.contentGiveUpAfter`,
///   so an address that never answers is not asked for ever;
/// - `401`: the sign-in expired. The client that sent the request signs in
///   again when it sees one, so the next attempt carries a new token.
///
/// What is left — `400`, `403`, `410` — says the request itself is wrong,
/// and repeating it would not change that: those spend the budget and end
/// up in the stuck list, where somebody can look at them.
bool isTransientAttachmentFailure(Object error) => switch (error) {
  http.ClientException() || TimeoutException() => true,
  AttachmentUnavailable(:final status) =>
    status == 401 ||
        status == 404 ||
        status == 408 ||
        status == 429 ||
        status >= 500,
  _ => false,
};
