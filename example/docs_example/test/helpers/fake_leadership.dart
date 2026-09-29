import 'dart:async';

import 'package:docs_example/features/sync/data/sync_leadership.dart';
import 'package:flutter/foundation.dart';

/// The tabs of one device in a test: the first member leads, the others
/// follow; what a follower asks reaches the one that leads, and when that
/// one closes the next member leads — what the browser's Web Lock and
/// `BroadcastChannel` do between real tabs.
final class FakeLeadershipGroup {
  final List<FakeLeadership> _members = [];

  /// A tab of the device: the lead while nobody else holds it.
  FakeLeadership member() {
    final member = FakeLeadership._(this, leads: _members.isEmpty);
    _members.add(member);
    return member;
  }

  FakeLeadership? get _leader {
    for (final member in _members) {
      if (member._leads.value) return member;
    }
    return null;
  }

  void _left(FakeLeadership member) {
    _members.remove(member);
    if (_leader == null && _members.isNotEmpty) {
      _members.first._leads.value = true;
    }
  }
}

final class FakeLeadership implements SyncLeadership {
  new _(this._group, {required bool leads}) : _leads = ValueNotifier(leads);

  final FakeLeadershipGroup _group;
  final ValueNotifier<bool> _leads;
  final _asked = StreamController<String>.broadcast();
  final _told = StreamController<String>.broadcast();

  /// What this tab asked the lead tab for.
  final asks = <String>[];

  @override
  ValueListenable<bool> get leads => _leads;

  @override
  void ask(String what) {
    asks.add(what);
    final leader = _group._leader;
    if (leader != null && !identical(leader, this)) leader._asked.add(what);
  }

  @override
  Stream<String> get asked => _asked.stream;

  @override
  void tell(String news) {
    if (!_leads.value) return;
    for (final member in _group._members) {
      if (!identical(member, this) && !member._told.isClosed) {
        member._told.add(news);
      }
    }
  }

  @override
  Stream<String> get told => _told.stream;

  @override
  Future<void> close() async {
    if (_asked.isClosed) return;
    _leads.value = false;
    _group._left(this);
    await _asked.close();
    await _told.close();
  }
}
