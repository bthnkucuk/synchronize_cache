import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// The lead of the tabs that share [name] — a device's databases of one
/// user: a Web Lock of that name, held for as long as the tab lives (the
/// browser lets go of it when the tab closes, and grants it to the next tab
/// that waits), and a `BroadcastChannel` of the same name for what the
/// others ask. A browser without Web Locks leads in every tab, as before.
SyncLeadership acquireSyncLeadership(String name) => _WebLeadership(name);

final class _WebLeadership implements SyncLeadership {
  new(this._name) {
    _channel = web.BroadcastChannel(_name);
    _channel.onmessage = ((web.MessageEvent event) {
      final data = event.data;
      if (!data.isA<JSString>()) return;
      final text = (data! as JSString).toDart;
      // What the lead tab tells is marked; the rest is what a tab asks.
      if (text.startsWith(_news)) {
        if (!_leads.value && !_told.isClosed) {
          _told.add(text.substring(_news.length));
        }
      } else if (_leads.value && !_asked.isClosed) {
        _asked.add(text);
      }
    }).toJS;
    // An old browser, or a page that is not a secure context, has none.
    if (!(web.window.navigator as JSObject).has('locks')) {
      _leads.value = true;
      return;
    }
    unawaited(
      web.window.navigator.locks
          .request(
            _name,
            web.LockOptions(mode: 'exclusive', signal: _abort.signal),
            ((web.Lock? lock) {
              if (_closed) return Future<void>.value().toJS;
              _leads.value = true;
              // Held until the tab goes, or [close] lets it go.
              return _release.future.toJS;
            }).toJS,
          )
          .toDart
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  final String _name;
  final _leads = ValueNotifier(false);
  final _asked = StreamController<String>.broadcast();
  final _told = StreamController<String>.broadcast();

  /// The mark of what the lead tab tells, on the channel.
  static const _news = 'lead:';
  final _release = Completer<void>();
  final _abort = web.AbortController();
  late final web.BroadcastChannel _channel;
  bool _closed = false;

  @override
  ValueListenable<bool> get leads => _leads;

  @override
  void ask(String what) {
    if (!_closed) _channel.postMessage(what.toJS);
  }

  @override
  Stream<String> get asked => _asked.stream;

  @override
  void tell(String news) {
    if (!_closed && _leads.value) _channel.postMessage('$_news$news'.toJS);
  }

  @override
  Stream<String> get told => _told.stream;

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_release.isCompleted) _release.complete();
    _abort.abort();
    _channel.close();
    await _asked.close();
    await _told.close();
  }
}
