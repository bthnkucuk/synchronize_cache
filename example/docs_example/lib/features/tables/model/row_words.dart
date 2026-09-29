import 'package:docs_example/design/design.dart' show AppTone;
import 'package:docs_example/features/sync_log/model/run_story.dart';
import 'package:docs_example/features/sync_log/model/sync_run.dart';

/// The fields of a record that say where it is in the sync, not what it
/// holds — left out when a row and the server's version are compared.
const _meta = {
  'id',
  'user_id',
  'device_id',
  'updated_at',
  'deleted_at',
  'deleted_at_local',
  'created_at',
};

/// A record of [kind] — a row's JSON, or the server's — in a few words: a
/// tag's name, a book's page, a tally's slots.
String describe(String kind, Map<String, Object?> json) {
  String word(Object? value) => showValue(value);
  return switch (kind) {
    'tags' || 'labels' => word(json['name']),
    'preferences' =>
      'theme ${json['theme']} · compact ${json['compact'] == true ? 'on' : 'off'}'
          ' · notifications ${json['notifications'] == true ? 'on' : 'off'}',
    'progress' => '${json['title']}: page ${json['page']} of ${json['pages']}',
    'counters' => '${json['name']}: ${word(json['counts'])}',
    'checklists' => word(json['title']),
    'checklist_items' =>
      '${word(json['title'])}${json['done'] == true ? ' · done' : ''}',
    'readings' => '${json['sensor']} ${json['value']}',
    _ => word(json['id']),
  };
}

/// The fields whose values differ between [here] and [server], leaving out
/// the sync's own — in words (`name`, `due date`). Only the fields the
/// server's record carries: the app's model fills a missing one in (a tag's
/// colour), which is no difference (QA round 4, N33).
List<String> differingFields(
  Map<String, Object?> here,
  Map<String, Object?> server,
) => [
  for (final key in server.keys)
    if (!_meta.contains(key) && !_same(here[key], server[key])) fieldName(key),
];

bool _same(Object? a, Object? b) {
  if (a is num && b is num) return a == b;
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.entries.every((e) => _same(e.value, b[e.key]));
  }
  return a == b;
}

/// Whether the last run's page of a record is worth a line under its row:
/// a conflict and how it was settled, a failure, a skipped row, or a change
/// that arrived from another device. A plain send is what the chip says.
bool isTold(SyncRunOperation op, SyncRun run) => switch (op.outcome) {
  SyncOpOutcome.conflict ||
  SyncOpOutcome.resolved ||
  SyncOpOutcome.unresolved ||
  SyncOpOutcome.failed ||
  SyncOpOutcome.stuck ||
  SyncOpOutcome.skipped => true,
  SyncOpOutcome.received => op.fromDevice != run.device,
  _ => false,
};

/// Whether [op] did something to its row: a pull that brought the version
/// the row already showed ("Already as the server has it" — a full resync,
/// a page read again — or a tombstone of a row deleted here already) did
/// nothing, and must not take the place of the run that did (QA round 3's
/// N6: the conflict's story of a tag gave way to "GET CHANGES — Already as
/// the server has it"). Everything else did: a send, a conflict, a change
/// that arrived.
bool changedTheRow(SyncRunOperation op, SyncRun run) =>
    op.outcome != SyncOpOutcome.received ||
    storyOf(op, run).mood != StoryMood.quiet;

/// What the last sync did to a row, in a line per field that changed hands:
/// `name: the server's “team” kept; yours “office” dropped`.
List<String> outcomeLines(OperationStory story) => [
  for (final field in story.fields)
    ?switch (field.winner) {
      FieldWinner.theirs =>
        "${field.name}: the server's ${field.server} kept"
            "${field.here == null ? '' : '; yours ${field.here} dropped'}",
      FieldWinner.yours =>
        '${field.name}: yours ${field.here} kept'
            "${field.server == null ? '' : "; the server's ${field.server} overwritten"}",
      FieldWinner.merged => '${field.name}: merged into ${field.result}',
      FieldWinner.arrived =>
        '${field.name}: ${field.here ?? '(none)'} → ${field.result}',
      FieldWinner.same => null,
    },
];

/// The tone a story is printed in.
AppTone toneOf(StoryMood mood) => switch (mood) {
  StoryMood.good => AppTone.positive,
  StoryMood.info => AppTone.info,
  StoryMood.caution => AppTone.caution,
  StoryMood.conflict => AppTone.conflict,
  StoryMood.bad => AppTone.negative,
  StoryMood.quiet => AppTone.neutral,
};
