/// Serves the web build the way a path-URL app needs: files as they are,
/// and `index.html` for every route of the app, so a refresh of
/// `/docs/quick-start` or a link to `/app/todos` opens the app there instead
/// of a 404.
///
/// ```sh
/// fvm flutter build web --release --no-web-resources-cdn
/// fvm dart run tool/serve_web.dart                  # http://localhost:8092
/// fvm dart run tool/serve_web.dart --port 9000 --dir build/web
/// ```
library;

import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_static/shelf_static.dart';

Future<void> main(List<String> args) async {
  final port = int.parse(_option(args, 'port') ?? '8092');
  final directory = _option(args, 'dir') ?? 'build/web';
  if (!File('$directory/index.html').existsSync()) {
    stderr.writeln(
      'No $directory/index.html: build first (fvm flutter build web --no-web-resources-cdn).',
    );
    exitCode = 1;
    return;
  }
  final server = await shelf_io.serve(
    logRequests().addHandler(webAppHandler(directory)),
    InternetAddress.loopbackIPv4,
    port,
  );
  stdout.writeln('Serving $directory on http://localhost:${server.port}');
}

/// The files of [directory], and its `index.html` for any other path
/// without a file extension — an app route. A missing file (`/missing.js`)
/// stays a 404: answering it with the page would hide the mistake.
Handler webAppHandler(String directory) {
  final files = createStaticHandler(directory, defaultDocument: 'index.html');
  final index = File('$directory/index.html');
  return (request) async {
    final response = await files(request);
    if (response.statusCode != HttpStatus.notFound) return response;
    final last = request.url.pathSegments.lastOrNull ?? '';
    if (last.contains('.')) return response;
    return Response.ok(
      index.openRead(),
      headers: {HttpHeaders.contentTypeHeader: 'text/html; charset=utf-8'},
    );
  };
}

String? _option(List<String> args, String name) {
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--$name' && i + 1 < args.length) return args[i + 1];
    if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
  }
  return null;
}
