import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shelf/shelf.dart';

import '../../tool/serve_web.dart';

/// `tool/serve_web.dart`: the web build's files, and `index.html` for the
/// app's routes, so a path URL survives a refresh.
void main() {
  late Directory build;
  late Handler handler;

  setUp(() {
    build = Directory.systemTemp.createTempSync('serve_web_test');
    File('${build.path}/index.html').writeAsStringSync('<html>app</html>');
    File('${build.path}/main.dart.js').writeAsStringSync('main();');
    Directory('${build.path}/assets/docs').createSync(recursive: true);
    File('${build.path}/assets/docs/quick-start.md').writeAsStringSync('# Q');
    handler = webAppHandler(build.path);
  });
  tearDown(() => build.deleteSync(recursive: true));

  Future<Response> get(String path) async =>
      await handler(Request('GET', Uri.parse('http://localhost$path')));

  test('serves the files as they are', () async {
    final script = await get('/main.dart.js');
    expect(script.statusCode, 200);
    expect(await script.readAsString(), 'main();');
    expect(
      await (await get('/assets/docs/quick-start.md')).readAsString(),
      '# Q',
    );
    expect(await (await get('/')).readAsString(), '<html>app</html>');
  });

  test("answers a route of the app with index.html", () async {
    for (final path in [
      '/docs/anything',
      '/docs/quick-start',
      '/app/todos',
      '/docs/search?q=cursor',
    ]) {
      final response = await get(path);
      expect(response.statusCode, 200, reason: path);
      expect(response.headers['content-type'], startsWith('text/html'));
      expect(await response.readAsString(), '<html>app</html>', reason: path);
    }
  });

  test('leaves a missing file a 404', () async {
    expect((await get('/missing.js')).statusCode, 404);
    expect((await get('/assets/docs/missing.md')).statusCode, 404);
  });
}
