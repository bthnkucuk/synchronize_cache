import 'package:soak/src/orchestrator/convergence.dart';
import 'package:test/test.dart';

void main() {
  final server = Holding.fromCanonical({
    'a': '["a","one"]',
    'b': '["b","two"]',
    'c': '["c","three"]',
  }, deleted: 1);

  test('the same rows are the same hash, whatever the order', () {
    final same = Holding.fromCanonical({
      'c': '["c","three"]',
      'a': '["a","one"]',
      'b': '["b","two"]',
    });
    expect(same.hash, server.hash);
    final convergence = Convergence.compare(
      atSeconds: 60,
      server: {'todos': server},
      devices: {
        'D1': {'todos': same},
        'D2': {'todos': same},
      },
    );
    expect(convergence.converged, isTrue);
    expect(convergence.kinds.single.toJson()['differences'], isEmpty);
  });

  test('a row missing, one extra, one different: each named', () {
    final device = Holding.fromCanonical({
      'a': '["a","one"]',
      'b': '["b","TWO"]',
      'd': '["d","four"]',
    });
    final convergence = Convergence.compare(
      atSeconds: 60,
      server: {'todos': server},
      devices: {
        'D1': {'todos': device},
      },
    );
    expect(convergence.converged, isFalse);
    final difference = convergence.kinds.single.differences.single;
    expect(difference.missing, ['c']);
    expect(difference.extra, ['d']);
    expect(difference.different, ['b']);
    expect(convergence.toJson()['converged'], isFalse);
  });

  test('a device that says nothing of a kind misses all of it', () {
    final convergence = Convergence.compare(
      atSeconds: 1,
      server: {'todos': server},
      devices: {'D1': const {}},
    );
    expect(convergence.kinds.single.differences.single.missing, [
      'a',
      'b',
      'c',
    ]);
  });

  test('what a device sends is read back', () {
    final state = {
      'live': 1,
      'deleted': 2,
      'hash': 'h',
      'rows': {'a': 'x'},
    };
    final holding = Holding.fromState(state);
    expect(holding.rows, {'a': 'x'});
    expect(holding.deleted, 2);
    expect(holding.live, 1);
  });
}
