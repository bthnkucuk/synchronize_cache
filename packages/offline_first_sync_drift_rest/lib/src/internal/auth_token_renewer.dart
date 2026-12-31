import 'dart:async';

/// Single-flight `401 Unauthorized` credential renewal shared across concurrent
/// requests of a [RestTransport].
///
/// Tracks the most recent rejected credentials (LRU capped at 16) so requests
/// queued behind a renewal carry the refreshed token immediately, while
/// requests that fail together coalesce into one token-refresh call.
final class AuthTokenRenewer {
  AuthTokenRenewer(this._provider);

  final FutureOr<String> Function() _provider;

  static const _maxTrackedReplaced = 16;

  final Set<String> _replacedAuths = {};
  String? _renewedAuth;
  ({String? rejected, Future<String?> future})? _renewing;

  /// Replaces [headers]`['Authorization']` with the latest renewed token when
  /// the header still carries a credential that was already rotated.
  void applyRenewed(Map<String, String> headers) {
    final renewed = _renewedAuth;
    final current = headers['Authorization'];
    if (renewed != null && current != null && _replacedAuths.remove(current)) {
      _replacedAuths.add(current);
      headers['Authorization'] = renewed;
    }
  }

  /// Renews the credentials carried by [headers] after a `401` response.
  ///
  /// Returns `true` when [headers] was updated with a fresh credential and the
  /// request is worth retrying; `false` when renewal failed, returned the same
  /// credential, or the transport was closed.
  Future<bool> renew(
    Map<String, String> headers, {
    required bool Function() isClosed,
  }) async {
    final rejected = headers['Authorization'];
    while (true) {
      if (isClosed()) return false;
      final renewed = _renewedAuth;
      if (renewed != null &&
          renewed != rejected &&
          _replacedAuths.contains(rejected)) {
        headers['Authorization'] = renewed;
        return true;
      }
      if (_renewing case final pending?) {
        final fresh = await pending.future;
        if (isClosed()) return false;
        if (fresh != null && fresh != rejected) {
          if (rejected != null && fresh == _renewedAuth) {
            _recordReplaced(rejected, fresh);
          }
          headers['Authorization'] = fresh;
          return true;
        }
        // If this in-flight renewal was already for our rejected token (or
        // failed to produce any usable token), do not trigger another refresh.
        if (pending.rejected == rejected || fresh == null) return false;
        // Otherwise an older token's renewal yielded our already-rejected
        // token: loop to renew [rejected] (coalescing with any peer).
        continue;
      }
      late final ({String? rejected, Future<String?> future}) entry;
      entry = (
        rejected: rejected,
        future: _fetchFresh(rejected).whenComplete(() {
          if (identical(_renewing, entry)) _renewing = null;
        }),
      );
      _renewing = entry;
      final fresh = await entry.future;
      if (isClosed() || fresh == null || fresh == rejected) return false;
      headers['Authorization'] = fresh;
      return true;
    }
  }

  void _recordReplaced(String rejected, String fresh) {
    _replacedAuths.remove(fresh);
    if (!_replacedAuths.contains(rejected) &&
        _replacedAuths.length >= _maxTrackedReplaced) {
      _replacedAuths.remove(_replacedAuths.first);
    }
    _replacedAuths.add(rejected);
    _renewedAuth = fresh;
  }

  Future<String?> _fetchFresh(String? rejected) async {
    try {
      final raw = _provider();
      final fresh = raw is String ? raw : await raw;
      if (fresh != rejected) {
        if (rejected != null) _recordReplaced(rejected, fresh);
        return fresh;
      }
    } on Object {
      // No new credentials: the request fails with the 401 it got.
    }
    _replacedAuths.clear();
    _renewedAuth = null;
    return null;
  }
}
