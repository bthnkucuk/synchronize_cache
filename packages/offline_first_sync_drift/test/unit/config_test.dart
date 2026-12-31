import 'package:offline_first_sync_drift/src/config.dart';
import 'package:offline_first_sync_drift/src/conflict_resolution.dart';
import 'package:test/test.dart';

void main() {
  group('SyncConfig', () {
    test('creates with default values', () {
      const config = SyncConfig();

      expect(config.pageSize, equals(500));
      expect(config.backoffMin, equals(const Duration(seconds: 1)));
      expect(config.backoffMax, equals(const Duration(minutes: 2)));
      expect(config.backoffMultiplier, equals(2.0));
      expect(config.fullResyncInterval, equals(const Duration(days: 7)));
      expect(config.conflictStrategy, equals(ConflictStrategy.autoPreserve));
      expect(config.conflictResolver, isNull);
      expect(config.mergeFunction, isNull);
      expect(config.maxConflictRetries, equals(3));
      expect(
        config.conflictRetryDelay,
        equals(const Duration(milliseconds: 500)),
      );
      expect(config.maxOutboxTryCount, equals(5));
      expect(config.pullEnabled, isTrue);
      expect(config.pullParentsByKind, isEmpty);
    });

    test('creates with custom values', () {
      Future<ConflictResolution> resolver(Conflict c) async =>
          const AcceptServer();

      Map<String, Object?> mergeFunc(
        Map<String, Object?> local,
        Map<String, Object?> server,
      ) => {...server, ...local};

      final config = SyncConfig(
        pageSize: 100,
        backoffMin: const Duration(milliseconds: 500),
        backoffMax: const Duration(minutes: 5),
        backoffMultiplier: 1.5,
        fullResyncInterval: const Duration(days: 14),
        conflictStrategy: ConflictStrategy.manual,
        conflictResolver: resolver,
        mergeFunction: mergeFunc,
        maxConflictRetries: 5,
        conflictRetryDelay: const Duration(seconds: 1),
        maxOutboxTryCount: 7,
        pullParentsByKind: const {
          'child': {'parent'},
        },
        pullEnabled: false,
      );

      expect(config.pageSize, equals(100));
      expect(config.backoffMin, equals(const Duration(milliseconds: 500)));
      expect(config.backoffMax, equals(const Duration(minutes: 5)));
      expect(config.backoffMultiplier, equals(1.5));
      expect(config.fullResyncInterval, equals(const Duration(days: 14)));
      expect(config.conflictStrategy, equals(ConflictStrategy.manual));
      expect(config.conflictResolver, isNotNull);
      expect(config.mergeFunction, isNotNull);
      expect(config.maxConflictRetries, equals(5));
      expect(config.conflictRetryDelay, equals(const Duration(seconds: 1)));
      expect(config.maxOutboxTryCount, equals(7));
      expect(config.pullParentsByKind, {
        'child': {'parent'},
      });
      expect(config.pullEnabled, isFalse);
    });

    test('copyWith preserves values when null passed', () {
      const original = SyncConfig(
        pageSize: 200,
        maxOutboxTryCount: 8,
        pushOnEnqueue: true,
      );

      final copied = original.copyWith();

      expect(copied.pageSize, equals(200));
      expect(copied.maxOutboxTryCount, equals(8));
      expect(copied.pushOnEnqueue, isTrue);
      expect(copied.backoffMin, equals(original.backoffMin));
    });

    test('copyWith updates specified values', () {
      const original = SyncConfig(pageSize: 200);

      final copied = original.copyWith(
        pageSize: 300,
        maxOutboxTryCount: 15,
        conflictStrategy: ConflictStrategy.serverWins,
      );

      expect(copied.pageSize, equals(300));
      expect(copied.maxOutboxTryCount, equals(15));
      expect(copied.conflictStrategy, equals(ConflictStrategy.serverWins));
      expect(copied.backoffMin, equals(original.backoffMin));
    });

    test('copyWith can update all values', () {
      Future<ConflictResolution> resolver(Conflict c) async =>
          const AcceptClient();

      Map<String, Object?> mergeFunc(
        Map<String, Object?> local,
        Map<String, Object?> server,
      ) => local;

      const original = SyncConfig();

      final copied = original.copyWith(
        pageSize: 1000,
        backoffMin: const Duration(seconds: 2),
        backoffMax: const Duration(minutes: 10),
        backoffMultiplier: 3.0,
        fullResyncInterval: const Duration(days: 30),
        conflictStrategy: ConflictStrategy.clientWins,
        conflictResolver: resolver,
        mergeFunction: mergeFunc,
        maxConflictRetries: 10,
        conflictRetryDelay: const Duration(seconds: 2),
        maxOutboxTryCount: 9,
        pushOnEnqueue: true,
        batchMultiKindSync: true,
        pullEnabled: false,
      );

      expect(copied.pageSize, equals(1000));
      expect(copied.backoffMin, equals(const Duration(seconds: 2)));
      expect(copied.backoffMax, equals(const Duration(minutes: 10)));
      expect(copied.backoffMultiplier, equals(3.0));
      expect(copied.fullResyncInterval, equals(const Duration(days: 30)));
      expect(copied.conflictStrategy, equals(ConflictStrategy.clientWins));
      expect(copied.conflictResolver, equals(resolver));
      expect(copied.mergeFunction, equals(mergeFunc));
      expect(copied.maxConflictRetries, equals(10));
      expect(copied.conflictRetryDelay, equals(const Duration(seconds: 2)));
      expect(copied.maxOutboxTryCount, equals(9));
      expect(copied.pushOnEnqueue, isTrue);
      expect(copied.batchMultiKindSync, isTrue);
      expect(copied.pullEnabled, isFalse);
    });
  });

  group('TableConflictConfig', () {
    test('creates with default values', () {
      const config = TableConflictConfig();

      expect(config.strategy, isNull);
      expect(config.resolver, isNull);
      expect(config.mergeFunction, isNull);
      // Null: lastWriteWins decides by the times (it was 'updatedAt', and
      // never read).
      expect(config.timestampField, isNull);
    });

    test('creates with custom values', () {
      Future<ConflictResolution> resolver(Conflict c) async =>
          const AcceptServer();

      Map<String, Object?> mergeFunc(
        Map<String, Object?> local,
        Map<String, Object?> server,
      ) => server;

      final config = TableConflictConfig(
        strategy: ConflictStrategy.lastWriteWins,
        resolver: resolver,
        mergeFunction: mergeFunc,
        timestampField: 'modified_at',
      );

      expect(config.strategy, equals(ConflictStrategy.lastWriteWins));
      expect(config.resolver, isNotNull);
      expect(config.mergeFunction, isNotNull);
      expect(config.timestampField, equals('modified_at'));
    });

    test('allows null strategy for global fallback', () {
      const config = TableConflictConfig(timestampField: 'lastModified');

      expect(config.strategy, isNull);
      expect(config.timestampField, equals('lastModified'));
    });
  });

  group('ConflictStrategy', () {
    test('has all expected values', () {
      expect(ConflictStrategy.values, hasLength(6));
      expect(ConflictStrategy.values, contains(ConflictStrategy.serverWins));
      expect(ConflictStrategy.values, contains(ConflictStrategy.clientWins));
      expect(ConflictStrategy.values, contains(ConflictStrategy.lastWriteWins));
      expect(ConflictStrategy.values, contains(ConflictStrategy.merge));
      expect(ConflictStrategy.values, contains(ConflictStrategy.manual));
      expect(ConflictStrategy.values, contains(ConflictStrategy.autoPreserve));
    });
  });
}
