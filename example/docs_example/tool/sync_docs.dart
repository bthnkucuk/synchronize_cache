/// Copies the repository's `docs/*.md` into `assets/docs/` and writes
/// `assets/docs/manifest.json`.
///
/// ```sh
/// fvm dart run tool/sync_docs.dart          # write the copies
/// fvm dart run tool/sync_docs.dart --check  # CI: exit 1 when they are stale
/// ```
///
/// Run from `example/docs_example`; the pages are read from the
/// repository's `docs/` only.
library;

import 'dart:io';

import 'docs_sync.dart';

void main(List<String> args) {
  final check = args.contains('--check');
  final app = File.fromUri(Platform.script).parent.parent;
  final docs = Directory('${app.parent.parent.path}/docs');
  final assets = Directory('${app.path}/assets/docs');

  final report = syncDocs(docs: docs, assets: assets, check: check);
  final pages = report.files.length - 1;
  if (check) {
    if (report.upToDate) {
      stdout.writeln('assets/docs is up to date with docs/ ($pages pages).');
      return;
    }
    stderr
      ..writeln('assets/docs is stale; run `dart run tool/sync_docs.dart`:')
      ..writeln(report.stale.map((name) => '  $name').join('\n'));
    exitCode = 1;
    return;
  }
  stdout.writeln(
    report.upToDate
        ? 'assets/docs was up to date ($pages pages).'
        : 'Wrote ${report.stale.length} files of assets/docs ($pages pages): '
              '${report.stale.join(', ')}',
  );
}
