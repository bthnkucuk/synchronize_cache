import 'package:url_launcher/url_launcher.dart';

import 'package:docs_example/core/logging/logging.dart';

/// Opens [url] outside the app — a new tab in a browser, the platform's
/// browser elsewhere.
Future<void> openExternal(Uri url) async {
  log(LogTopic.route, 'Opening $url outside the app');
  final opened = await launchUrl(url, webOnlyWindowName: '_blank');
  if (!opened) {
    log(LogTopic.route, 'Could not open $url', level: LogLevel.warning);
  }
}
