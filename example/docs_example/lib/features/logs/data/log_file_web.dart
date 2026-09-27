import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Hands [content] to the browser as a download named [name] — a `Blob`
/// behind a link that is clicked and thrown away — and says where it went.
Future<String> saveLogFile(
  String name,
  String content, {
  required String mimeType,
}) async {
  final blob = web.Blob(
    [content.toJS].toJS,
    web.BlobPropertyBag(type: mimeType),
  );
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body?.appendChild(link);
  link.click();
  link.remove();
  web.URL.revokeObjectURL(url);
  return 'your downloads';
}
