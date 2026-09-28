import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Listens to the page's `beforeunload`: while [ask] says something would
/// be lost, the browser asks the reader to confirm leaving. Returns what
/// stops listening.
void Function() attachLeaveQuestion(bool Function() ask) {
  final listener = ((web.BeforeUnloadEvent event) {
    if (!ask()) return;
    // What a page does to be asked about: the browser shows its own words.
    event.preventDefault();
    event.returnValue = '';
  }).toJS;
  web.window.addEventListener('beforeunload', listener);
  return () => web.window.removeEventListener('beforeunload', listener);
}
