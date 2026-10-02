import 'dart:math';

import 'package:meta/meta.dart';
import 'package:offline_first_sync_conformance/src/check.dart';
import 'package:offline_first_sync_conformance/src/wire.dart';

/// A record as a write answered it: its id, its version as the server wrote
/// it ([raw]) and as a point in time ([at]).
@immutable
final class Version {
  const Version({
    required this.id,
    required this.raw,
    required this.at,
    required this.record,
    required this.exchange,
  });

  final String id;

  /// The `updated_at` exactly as the server sent it.
  final Object raw;
  final DateTime at;
  final Map<String, Object?> record;

  /// The answer it was read from.
  final Exchange exchange;

  /// The version as the client sends it back: `_baseUpdatedAt`,
  /// `updatedSince`.
  String get base => clientForm(at);

  /// [record] read from [exchange], or null when the answer is not a 2xx
  /// whose body is a record with a readable version.
  static Version? from(Exchange exchange, {String? id}) {
    if (!exchange.ok) return null;
    final record = recordOf(exchange.json);
    if (record == null) return null;
    final raw = rawUpdatedAtOf(record);
    final at = parsedTimestamp(raw);
    if (raw == null || at == null) return null;
    return Version(
      id: idOf(record) ?? id ?? '',
      raw: raw,
      at: at,
      record: record,
      exchange: exchange,
    );
  }
}

/// The kit's records: their ids, the bodies it writes, and every id it
/// wrote, so that the run can delete them at the end.
///
/// Every id starts with `conformance-<run>-`: the kit never reads, writes
/// or deletes a record that is not its own.
final class Fixtures {
  Fixtures({
    required this.run,
    required this.wire,
    required Map<String, Object?> sample,
  }) : sample = Map.unmodifiable(sample),
       variedField = _variedFieldOf(sample);

  /// This run's id: 8 hex digits.
  final String run;
  final Wire wire;

  /// One record the kind accepts (without the reserved fields).
  final Map<String, Object?> sample;

  /// The field the kit changes from write to write, so that every write is
  /// a change it can see; null when [sample] has no text field.
  final String? variedField;

  /// Every id the kit wrote (or had the client write), in order.
  final Set<String> written = {};

  var _ids = 0;
  var _keys = 0;
  var _writes = 0;
  final _random = Random.secure();

  /// `conformance-<run>-`.
  String get prefix => 'conformance-$run-';

  /// A new id of the kit's, remembered for the clean-up: `<prefix><label>-007`.
  String newId(String label) {
    final id = '$prefix$label-${(++_ids).toString().padLeft(3, '0')}';
    written.add(id);
    return id;
  }

  /// Remembers [id] as the kit's — one made by the caller, such as the
  /// encoded one.
  String own(String id) {
    written.add(id);
    return id;
  }

  /// An idempotency key: a UUID, as the client's operations have.
  String key() {
    _keys++;
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')];
    return '${hex.sublist(0, 4).join()}-${hex.sublist(4, 6).join()}-'
        '${hex.sublist(6, 8).join()}-${hex.sublist(8, 10).join()}-'
        '${hex.sublist(10).join()}';
  }

  /// How many keys the run made.
  int get keysMade => _keys;

  /// [sample] with [variedField] marked as write number [n] (a new number
  /// each call when [n] is null).
  Map<String, Object?> body([int? n]) {
    final number = n ?? ++_writes;
    final field = variedField;
    if (field == null) return {...sample};
    return {...sample, field: '${sample[field]} $run #$number'};
  }

  /// The value [body] gives [variedField] for write [n].
  Object? markOf(int n) => body(n)[variedField];

  /// A new record of the kit's, written with `PUT` and no base.
  ///
  /// Throws a [SetupFailure] when the server does not answer with the record
  /// and a version it can be read by — the check that needed it is then
  /// skipped (`upsert.create` says why).
  Future<Version> create(String label, {int? n}) async {
    final id = newId(label);
    final exchange = await wire.put(id, {'id': id, ...body(n)}, key: key());
    return Version.from(exchange, id: id) ??
        (throw SetupFailure(
          'PUT of a new record ($id) did not answer a 2xx with the record and '
          'its version: ${exchange.statusLine}',
          exchange,
        ));
  }

  /// [version]'s record written again with [version] as its base.
  Future<Version> update(Version version, {int? n}) async {
    final exchange = await wire.put(version.id, {
      'id': version.id,
      ...body(n),
      '_baseUpdatedAt': version.base,
    }, key: key());
    return Version.from(exchange, id: version.id) ??
        (throw SetupFailure(
          'PUT with the version it answered as the base did not answer a 2xx '
          'with the record: ${exchange.statusLine}',
          exchange,
        ));
  }

  static String? _variedFieldOf(Map<String, Object?> sample) {
    const preferred = [
      'title',
      'name',
      'text',
      'body',
      'note',
      'notes',
      'description',
      'label',
    ];
    for (final key in preferred) {
      if (sample[key] is String) return key;
    }
    for (final MapEntry(:key, :value) in sample.entries) {
      if (value is String) return key;
    }
    return null;
  }
}
