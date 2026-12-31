import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';
import 'package:test/test.dart';

void main() {
  group('ConflictResolutionResult', () {
    test('ConflictResolved has resolved true and optional data', () {
      const result = ConflictResolved(resolution: AcceptServer());

      expect(result.resolved, isTrue);
      expect(result.resolution, const AcceptServer());
      expect(result.resultData, isNull);
    });

    test('ConflictResolved carries resultData', () {
      const result = ConflictResolved(
        resolution: AcceptClient(),
        resultData: {'id': '123', 'name': 'Test'},
      );

      expect(result.resolved, isTrue);
      expect(result.resultData, isNotNull);
      expect(result.resultData!['id'], '123');
      expect(result.resultData!['name'], 'Test');
    });

    test('ConflictUnresolved has resolved false', () {
      const result = ConflictUnresolved();

      expect(result.resolved, isFalse);
      expect(result.resultData, isNull);
    });

    test('ConflictUnresolved carries resolution and error', () {
      const err = NetworkException('offline');
      const result = ConflictUnresolved(
        resolution: DeferResolution(),
        error: err,
      );

      expect(result.resolved, isFalse);
      expect(result.resolution, const DeferResolution());
      expect(result.error, same(err));
    });

    test('can be const', () {
      const ConflictResolutionResult result1 = ConflictResolved(
        resolution: AcceptServer(),
      );
      const ConflictResolutionResult result2 = ConflictUnresolved();

      expect(result1.resolved, isNot(result2.resolved));
    });

    test('resultData can contain complex objects', () {
      const result = ConflictResolved(
        resolution: AcceptMerged({}),
        resultData: {
          'id': '123',
          'nested': {'key': 'value'},
          'list': [1, 2, 3],
        },
      );

      expect(result.resultData!['nested'], {'key': 'value'});
      expect(result.resultData!['list'], [1, 2, 3]);
    });
  });
}
