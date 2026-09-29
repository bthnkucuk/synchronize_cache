import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/sync_log/data/sync_wire.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// A change another device made, as a pull brought it here: which device
/// wrote it, of which kind, what it is called, when the server stored it —
/// and when it arrived on this device.
@immutable
final class RemoteChange {
  const new({
    required this.device,
    required this.kind,
    required this.at,
    required this.arrivedAt,
    this.title,
  });

  /// The device that wrote it (`device_id`): `B`, or `LAB` for the Sync
  /// lab's pretend other device.
  final String device;

  /// Its kind: `todos`, `notes`…
  final String kind;

  /// What it is called, when it says.
  final String? title;

  /// When the server stored it (`updated_at`, the server's clock).
  final DateTime at;

  /// When the pull that brought it read it here (this device's clock).
  final DateTime arrivedAt;

  /// How long it took from the server to this device.
  Duration get travelled {
    final took = arrivedAt.difference(at);
    return took.isNegative ? Duration.zero : took;
  }

  /// How long ago it was made, at [now] — never less than the time it took
  /// to get here: a clock that ticks once a second is up to a second behind
  /// the moment it arrived.
  Duration agoAt(DateTime now) {
    final since = (now.isAfter(arrivedAt) ? now : arrivedAt).difference(at);
    return since.isNegative ? Duration.zero : since;
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteChange &&
      other.device == device &&
      other.kind == kind &&
      other.title == title &&
      other.at == at &&
      other.arrivedAt == arrivedAt;

  @override
  int get hashCode => Object.hash(device, kind, title, at, arrivedAt);

  @override
  String toString() => 'RemoteChange($kind from $device at $at)';
}

/// The newest change another device made that a pull brought to this one —
/// what the sync panel says in "Last change from device B · 0.6 s ago".
///
/// It reads the pulled pages on the wire ([record], fed by the sync's own
/// client): a row counts when another device wrote it (`device_id`) and this
/// device did not have that version already. With two windows of the demo
/// on the page, a todo ticked in one arrives in the other, and this says
/// from where and how fast.
final class RemoteChanges extends CubitSignal<RemoteChange?> {
  /// [self] is this device's id: its own rows coming back are no news.
  new({required this.self, DateTime Function()? now})
    : _now = now ?? DateTime.now,
      super(
        initialState: null,
        options: const SignalOptions(name: 'RemoteChanges'),
      );

  final String self;
  final DateTime Function() _now;

  /// Takes the newest change of another device from a pulled page.
  void record(WireFact fact) {
    if (isClosed || fact is! PullFact) return;
    final arrivedAt = _now();
    RemoteChange? newest;
    for (final pulled in fact.rows) {
      final row = pulled.row;
      final device = row['device_id'];
      if (device is! String || device.isEmpty || device == self) continue;
      final at = _time(row['updated_at']);
      if (at == null) continue;
      // The version this device had already: nothing arrived.
      if (pulled.before case final before?
          when _time(before['updated_at']) == at) {
        continue;
      }
      if (newest != null && !at.isAfter(newest.at)) continue;
      final title = row['title'];
      newest = RemoteChange(
        device: device,
        kind: fact.kind,
        title: title is String && title.isNotEmpty ? title : null,
        at: at,
        arrivedAt: arrivedAt,
      );
    }
    final last = value;
    if (newest == null || (last != null && !newest.at.isAfter(last.at))) {
      return;
    }
    emit(newest);
  }

  static DateTime? _time(Object? raw) =>
      raw is String ? DateTime.tryParse(raw)?.toUtc() : null;
}
