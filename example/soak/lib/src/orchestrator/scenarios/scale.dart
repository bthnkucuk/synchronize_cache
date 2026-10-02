import 'dart:math' as math;

import 'package:drift/drift.dart' show DataClass;
import 'package:soak/src/device/generic_kinds.dart';
import 'package:soak/src/device/kinds.dart';
import 'package:soak/src/orchestrator/fleet.dart';
import 'package:soak/src/orchestrator/report.dart';
import 'package:soak/src/orchestrator/run_context.dart';
import 'package:soak/src/stats.dart';

/// Puts [rows] rows of each of [kinds] on the server for the run's user,
/// through the sync API (`PUT /<kind>/<id>`, 16 at a time), as another
/// device (`SEED`) would have written them; returns the seconds it took.
Future<double> seed(
  RunContext run,
  List<String> kinds,
  int rows, {
  int bodyBytes = 0,
}) async {
  final watch = Stopwatch()..start();
  final random = math.Random(42);
  for (final name in kinds) {
    final SoakKind<DataClass> kind = name == 'notes' && bodyBytes > 0
        ? NoteKind(bodyBytes: bodyBytes)
        : soakKind(name);
    final now = DateTime.now().toUtc();
    const chunk = 5000;
    for (var from = 0; from < rows; from += chunk) {
      final batch = [
        for (var i = from; i < math.min(rows, from + chunk); i++)
          kind.toWire(
            kind.create(
              id: 'seed-$name-${i.toString().padLeft(7, '0')}',
              user: run.user,
              device: 'SEED',
              n: i,
              now: now,
              random: random,
            ),
          ),
      ];
      final taken = await run.api.put(name, batch);
      if (taken != batch.length) {
        throw StateError('The server took $taken of ${batch.length} $name');
      }
    }
    run.log('  seeded $rows $name in ${watch.elapsed.inSeconds} s');
  }
  final seconds = watch.elapsedMilliseconds / 1000;
  run.report.note(
    run.seconds,
    'seeded ${kinds.length} × $rows rows in ${seconds.toStringAsFixed(1)} s '
    '(${(kinds.length * rows / seconds).toStringAsFixed(0)} rows/s through '
    'the API)',
  );
  run.report.extra['seed'] = {
    'kinds': kinds,
    'rowsPerKind': rows,
    'seconds': seconds,
    'rowsPerSecond': kinds.length * rows / seconds,
    'backendRss': await run.backend?.rss(),
  };
  return seconds;
}

/// Waits for [link]'s result and keeps it in the report.
Future<Map<String, Object?>> resultOf(
  RunContext run,
  DeviceLink link, {
  Duration timeout = const Duration(hours: 2),
}) async {
  final result = await link.next('result', timeout: timeout);
  run.report.deviceResults[link.name] = result;
  return result;
}

String _ms(Object? ms) => ms == null ? '—' : '${ms}ms';

int _requests(Map<String, Object?> step, String method) {
  final requests = (step['requests'] as Map<String, Object?>?) ?? const {};
  return requests.entries
      .where((e) => e.key.startsWith('$method '))
      .fold(0, (sum, e) => sum + (e.value! as int));
}

/// `pull`: [SoakOptions.rows] rows of each of [SoakOptions.pullKinds] kinds
/// on the server; a fresh device pulls them (its first sync, a full
/// resync), indexes them when asked, pulls them again with a full resync,
/// and once more with one that clears the tables.
Future<void> runPull(RunContext run) async {
  final options = run.options;
  await run.open();
  const order = ['todos', 'notes', 'tags', 'labels', 'readings'];
  // More kinds than the demo has: the generic ones, which only the
  // many-kinds server (`--backend kinds`) serves.
  final kinds = options.pullKinds > order.length
      ? GenericKind.first(options.pullKinds)
      : order.take(math.max(1, options.pullKinds)).toList();
  if (options.pullKinds > order.length && options.backend != 'kinds') {
    throw StateError(
      '--pull-kinds ${options.pullKinds}: the demo backend serves the demo\'s '
      'kinds only; run it with --backend kinds',
    );
  }
  await seed(run, kinds, options.rows);
  final rssAfterSeed = await run.backend?.rss();
  final [link] = await run.launch([
    run.deviceConfig(
      0,
      mission: 'pull',
      kinds: kinds,
      feed: 'none',
      noAutoSync: true,
      noEdits: true,
      writesPerSecond: 0,
    ),
  ]);
  final result = await resultOf(run, link);
  final expected = kinds.length * options.rows;
  for (final step in ['first', 'fullResync', 'fullResyncClear']) {
    final measured = result[step]! as Map<String, Object?>;
    final pulled = measured['pulled'] as int?;
    run.report.verdicts.add(
      Verdict(
        check: 'pull: $step brings every row',
        passed: pulled == expected && measured['failed'] == null,
        evidence:
            '$pulled of $expected rows in ${_ms(measured['ms'])}, '
            '${_requests(measured, 'GET')} GETs, '
            '${megabytes(measured['bytesIn'] as num?)} in; RSS '
            '${megabytes(measured['rssBefore'] as num?)} → peak '
            '${megabytes(measured['rssPeak'] as num?)}'
            '${measured['failed'] == null ? '' : '; failed: ${measured['failed']}'}',
      ),
    );
  }
  final rows = result['rows']! as Map<String, Object?>;
  run.report.verdicts.add(
    Verdict(
      check: 'pull: the device holds every row',
      passed: rows.values.every((n) => n == options.rows),
      evidence: '$rows; database ${result['db']}',
    ),
  );
  if (result['index'] case final Map<String, Object?> index
      when index['indexMs'] != null) {
    run.report.verdicts.add(
      Verdict(
        check: 'pull: the search engine indexes them',
        passed: index['found'] != null,
        evidence:
            'start ${_ms(index['startMs'])}, indexed in '
            '${_ms(index['indexMs'])} (${index['stats']}); a search '
            '${_ms(index['searchMs'])}, ${index['found']} found; RSS peak '
            '${megabytes(index['rssPeak'] as num?)}; database '
            '${index['db']}',
      ),
    );
  }
  run.report.extra['backendRssAfterSeed'] = rssAfterSeed;
  await run.close();
}

/// `push`: [SoakOptions.rows] operations queued while the device syncs
/// nothing, then one sync — with or without coalescing, batch or single,
/// and with [SoakOptions.hotEdits] edits of one row ahead of them.
Future<void> runPush(RunContext run) async {
  final options = run.options;
  await run.open();
  final [link] = await run.launch([
    run.deviceConfig(
      0,
      mission: 'push',
      kinds: const ['todos'],
      feed: 'none',
      noAutoSync: true,
      noEdits: true,
      writesPerSecond: 0,
      pushOps: options.rows,
      hotEdits: options.hotEdits,
    ),
  ]);
  final result = await resultOf(run, link);
  final push = result['push']! as Map<String, Object?>;
  final latencies = (push['latencies'] as Map<String, Object?>?) ?? const {};
  run.report.verdicts.add(
    Verdict(
      check: 'push: every operation goes out',
      passed: result['pendingAfter'] == 0 && push['failed'] == null,
      evidence:
          '${result['queued']} queued in ${_ms(result['queueMs'])} '
          '(${result['outboxRows']} outbox rows, database '
          '${result['dbQueued']}); pushed ${push['pushed']} in '
          '${_ms(push['ms'])}: ${push['requests']}, '
          '${result['batches']} push batches, request latency $latencies; '
          '${result['pendingAfter']} left',
    ),
  );
  if (options.hotEdits > 0) {
    final last = result['othersLastBatch'] as int?;
    run.report.verdicts.add(
      Verdict(
        check: 'push: the hot row does not hold the others back',
        passed:
            result['othersAcked'] == options.rows &&
            last != null &&
            last <= (options.rows / options.pageSize).ceil() + 1,
        evidence:
            '${result['othersAcked']} of ${options.rows} other rows went out, '
            'the last of them in push batch $last of ${result['batches']}; '
            'the hot row (${options.hotEdits} edits) finished in batch '
            '${result['hotRowBatch']}',
      ),
    );
  }
  await run.close();
}

/// `big-rows`: one device writes [SoakOptions.bigRows] notes of
/// [SoakOptions.bytes] each and pushes them; another pulls them (and
/// indexes them with `--search`).
Future<void> runBigRows(RunContext run) async {
  final options = run.options;
  await run.open();
  final [writer] = await run.launch([
    run.deviceConfig(
      0,
      mission: 'bigRows',
      kinds: const ['notes'],
      feed: 'none',
      noAutoSync: true,
      noEdits: true,
      writesPerSecond: 0,
      bigRows: options.bigRows,
      bigRowBytes: options.bytes,
    ),
  ]);
  final written = await resultOf(run, writer);
  final push = written['push']! as Map<String, Object?>;
  run.report.verdicts.add(
    Verdict(
      check: 'big rows: pushed',
      passed: push['pushed'] == options.bigRows,
      evidence:
          '${options.bigRows} notes of ${options.bytes} code units '
          '(${written['utf8BytesEach']} bytes of UTF-8 each), written in '
          '${_ms(written['writeMs'])}; pushed ${push['pushed']} in '
          '${_ms(push['ms'])} (${push['requests']}, '
          '${megabytes(push['bytesOut'] as num?)} out); RSS peak '
          '${megabytes(push['rssPeak'] as num?)}; database '
          '${written['dbAfterWrite']}',
    ),
  );
  final [reader] = await run.launch([
    run.deviceConfig(
      1,
      mission: 'pull',
      kinds: const ['notes'],
      feed: 'none',
      noAutoSync: true,
      noEdits: true,
      writesPerSecond: 0,
    ),
  ]);
  final pulled = await resultOf(run, reader);
  final first = pulled['first']! as Map<String, Object?>;
  run.report.verdicts.add(
    Verdict(
      check: 'big rows: pulled',
      passed: first['pulled'] == options.bigRows,
      evidence:
          '${first['pulled']} in ${_ms(first['ms'])}, '
          '${_requests(first, 'GET')} GETs, '
          '${megabytes(first['bytesIn'] as num?)} in; RSS '
          '${megabytes(first['rssBefore'] as num?)} → peak '
          '${megabytes(first['rssPeak'] as num?)}',
    ),
  );
  if (pulled['index'] case final Map<String, Object?> index
      when index['indexMs'] != null) {
    run.report.verdicts.add(
      Verdict(
        check: 'big rows: indexed',
        passed: index['found'] != null,
        evidence:
            'indexed in ${_ms(index['indexMs'])} (${index['stats']}); RSS '
            'peak ${megabytes(index['rssPeak'] as num?)}; database '
            '${index['db']}',
      ),
    );
  }
  await run.check([writer, reader], resume: false, kinds: const ['notes']);
  await run.close();
}

/// `pages`: [SoakOptions.rows] small rows pulled by one device in pages of
/// [SoakOptions.pageSize] and by another in pages of
/// [SoakOptions.smallPageSize].
Future<void> runPages(RunContext run) async {
  final options = run.options;
  await run.open();
  await seed(run, const ['tags'], options.rows);
  final results = <int, Map<String, Object?>>{};
  for (final (index, size) in [
    (0, options.pageSize),
    (1, options.smallPageSize),
  ]) {
    final [link] = await run.launch([
      run.deviceConfig(
        index,
        mission: 'pull',
        kinds: const ['tags'],
        feed: 'none',
        noAutoSync: true,
        noEdits: true,
        writesPerSecond: 0,
        pageSize: size,
        search: false,
      ),
    ]);
    results[size] = await resultOf(run, link);
  }
  for (final MapEntry(key: size, value: result) in results.entries) {
    final first = result['first']! as Map<String, Object?>;
    run.report.verdicts.add(
      Verdict(
        check: 'pages of $size',
        passed: first['pulled'] == options.rows,
        evidence:
            '${first['pulled']} rows in ${_ms(first['ms'])}, '
            '${_requests(first, 'GET')} GETs, RSS peak '
            '${megabytes(first['rssPeak'] as num?)}; request latency '
            '${first['latencies']}',
      ),
    );
  }
  await run.close();
}

/// `big-db`: a device whose database holds [SoakOptions.dbMegabytes] of
/// rows it has as if it had pulled them, doing ordinary syncs of ten edits
/// each; compared with the same syncs on a database of a few rows.
Future<void> runBigDb(RunContext run) async {
  final options = run.options;
  await run.open();
  final results = <String, Map<String, Object?>>{};
  for (final (index, megabytes, name) in [
    (0, 1, 'SMALL'),
    (1, options.dbMegabytes, 'BIG'),
  ]) {
    final [link] = await run.launch([
      run.deviceConfig(
        index,
        mission: 'bigDb',
        kinds: const ['todos'],
        feed: 'none',
        noAutoSync: true,
        noEdits: true,
        writesPerSecond: 0,
        ballastMegabytes: megabytes,
        bigDbSyncs: options.bigDbSyncs,
        name: name,
      ),
    ]);
    results[name] = await resultOf(
      run,
      link,
      timeout: const Duration(hours: 3),
    );
    await link.stop();
  }
  final small = results['SMALL']!;
  final big = results['BIG']!;
  final smallP50 = small['syncP50'] as num?;
  final bigP50 = big['syncP50'] as num?;
  run.report.verdicts.add(
    Verdict(
      check: 'big db: an ordinary sync stays fast',
      passed:
          smallP50 != null &&
          bigP50 != null &&
          bigP50 <= math.max(smallP50 * 3, smallP50 + 100),
      evidence:
          'database of ${megabytes((big['db'] as Map?)?['bytes'] as num?)} '
          '(${big['seededRows']} rows, filled in ${_ms(big['fillMs'])}): '
          'syncs of 10 edits ${big['syncMs']} ms, p50 $bigP50 ms; on '
          '${megabytes((small['db'] as Map?)?['bytes'] as num?)}: '
          '${small['syncMs']} ms, p50 $smallP50 ms',
    ),
  );
  await run.close();
}
