import 'package:soak/src/device/device.dart' show hashRows, rowHash;

/// What one holder — a device or the server — has of one kind: its live
/// rows by id (each a short hash of its canonical form), the hash of all of
/// them, and how many rows it holds as deleted.
final class const Holding({
  required final Map<String, String> rows,
  required final String hash,
  required final int deleted,
}) {
  /// What the server's live rows ([canonicalById]) come to.
  factory fromCanonical(Map<String, String> canonicalById, {int deleted = 0}) =>
      Holding(
        rows: {
          for (final MapEntry(:key, :value) in canonicalById.entries)
            key: rowHash(value),
        },
        hash: hashRows(canonicalById),
        deleted: deleted,
      );

  /// What a device's `state` message says of one kind.
  factory fromState(Map<String, Object?> kind) => Holding(
    rows: {
      for (final MapEntry(:key, :value)
          in (kind['rows']! as Map<String, Object?>).entries)
        key: value! as String,
    },
    hash: kind['hash']! as String,
    deleted: kind['deleted']! as int,
  );

  int get live => rows.length;
}

/// How one device differs from the server in one kind.
final class const Difference({
  required final String device,
  required final List<String> missing,
  required final List<String> extra,
  required final List<String> different,
}) {
  bool get none => missing.isEmpty && extra.isEmpty && different.isEmpty;

  Map<String, Object?> toJson({int limit = 20}) => {
    'device': device,
    'missing': missing.length,
    'extra': extra.length,
    'different': different.length,
    'missingIds': missing.take(limit).toList(),
    'extraIds': extra.take(limit).toList(),
    'differentIds': different.take(limit).toList(),
  };
}

/// One kind across the server and every device.
final class const KindConvergence({
  required final String kind,
  required final Holding server,
  required final Map<String, Holding> devices,
  required final List<Difference> differences,
}) {
  bool get converged => differences.every((d) => d.none);

  Map<String, Object?> toJson() => {
    'kind': kind,
    'converged': converged,
    'serverLive': server.live,
    'serverDeleted': server.deleted,
    'serverHash': server.hash,
    'devices': {
      for (final MapEntry(key: name, value: holding) in devices.entries)
        name: {
          'live': holding.live,
          'deleted': holding.deleted,
          'hash': holding.hash,
          'sameAsServer': holding.hash == server.hash,
        },
    },
    'differences': [
      for (final difference in differences)
        if (!difference.none) difference.toJson(),
    ],
  };
}

/// Whether every device holds what the server holds — the same live rows,
/// each the same in its canonical form — kind by kind.
final class const Convergence({
  required final double atSeconds,
  required final List<KindConvergence> kinds,
  final Map<String, Map<String, Map<String, String?>>> samples = const {},
}) {
  /// Compares [devices] (device → kind → holding) with [server] (kind →
  /// holding).
  factory compare({
    required double atSeconds,
    required Map<String, Holding> server,
    required Map<String, Map<String, Holding>> devices,
  }) => Convergence(
    atSeconds: atSeconds,
    kinds: [
      for (final MapEntry(key: kind, value: serverHolding) in server.entries)
        KindConvergence(
          kind: kind,
          server: serverHolding,
          devices: {
            for (final MapEntry(key: device, value: kinds) in devices.entries)
              device: ?kinds[kind],
          },
          differences: [
            for (final MapEntry(key: device, value: kinds) in devices.entries)
              diff(device, serverHolding, kinds[kind]),
          ],
        ),
    ],
  );

  /// How [device]'s [holding] differs from [server]'s.
  static Difference diff(String device, Holding server, Holding? holding) {
    if (holding == null) {
      return Difference(
        device: device,
        missing: server.rows.keys.toList()..sort(),
        extra: const [],
        different: const [],
      );
    }
    if (holding.hash == server.hash) {
      return Difference(
        device: device,
        missing: const [],
        extra: const [],
        different: const [],
      );
    }
    final missing = <String>[];
    final different = <String>[];
    for (final MapEntry(key: id, value: hash) in server.rows.entries) {
      final mine = holding.rows[id];
      if (mine == null) {
        missing.add(id);
      } else if (mine != hash) {
        different.add(id);
      }
    }
    final extra = [
      for (final id in holding.rows.keys)
        if (!server.rows.containsKey(id)) id,
    ];
    return Difference(
      device: device,
      missing: missing..sort(),
      extra: extra..sort(),
      different: different..sort(),
    );
  }

  bool get converged => kinds.every((kind) => kind.converged);

  /// With [samples] — the canonical forms of some differing rows, on the
  /// server and on the device — for the report.
  Convergence withSamples(
    Map<String, Map<String, Map<String, String?>>> samples,
  ) => Convergence(atSeconds: atSeconds, kinds: kinds, samples: samples);

  Map<String, Object?> toJson() => {
    'atSeconds': atSeconds,
    'converged': converged,
    'kinds': [for (final kind in kinds) kind.toJson()],
    if (samples.isNotEmpty) 'samples': samples,
  };
}
