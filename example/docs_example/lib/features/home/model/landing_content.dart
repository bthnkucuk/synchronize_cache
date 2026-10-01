import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// What the landing page says — the landing copy of the old VitePress
/// documentation site (its `index.md`, removed with it), brought up to date:
/// the current versions, the search and wake packages, and no claim the code
/// does not back.

/// One thing the family does.
final class LandingFeature {
  const new({
    required this.icon,
    required this.title,
    required this.details,
    this.doc,
  });

  final IconData icon;
  final String title;
  final String details;

  /// The page that tells more: `slug` or `slug#anchor`.
  final String? doc;
}

const landingFeatures = [
  LandingFeature(
    icon: LucideIcons.send,
    title: 'Outbox pattern',
    details:
        'Write locally, queue to the outbox, push when online. A write and '
        'its queue entry commit together, so nothing is lost between them.',
    doc: 'sync-engine',
  ),
  LandingFeature(
    icon: LucideIcons.gitMerge,
    title: 'Six conflict strategies',
    details:
        'autoPreserve, serverWins, clientWins, lastWriteWins, merge, manual — '
        'pick one per table. Field-level tracking for smart merges.',
    doc: 'conflict-resolution',
  ),
  LandingFeature(
    icon: LucideIcons.database,
    title: 'Built on drift',
    details:
        'Type-safe SQL, reactive streams, code generation. Not a wrapper — '
        'drift is the foundation. Full offline CRUD out of the box.',
    doc: 'database-tables',
  ),
  LandingFeature(
    icon: LucideIcons.plug,
    title: 'Any backend',
    details:
        'REST, GraphQL, gRPC, WebSocket — implement TransportAdapter and '
        "you're done. No vendor lock-in, no SaaS dependency.",
    doc: 'backend-transport',
  ),
  LandingFeature(
    icon: LucideIcons.search,
    title: 'Full-text search',
    details:
        'search_engine indexes your drift tables with FTS5: SQLite triggers '
        'queue every write, whoever made it, and a hit shows where it '
        'matched. The search of these docs runs on it.',
    doc: 'search-engine',
  ),
  LandingFeature(
    icon: LucideIcons.radioTower,
    title: 'Live wake-ups',
    details:
        'sync_socket_wake_listener wakes the engine when the server says a '
        'kind changed: another device\'s change arrives in about a second, '
        'over socket.io or a plain WebSocket.',
    doc: 'flutter-integration#6-live-updates--sync-when-the-server-says-so',
  ),
  LandingFeature(
    icon: LucideIcons.refreshCw,
    title: 'Smart sync',
    details:
        'Cursor-based pagination for pulls, batch push for writes, '
        'exponential backoff on failures. Handles flaky networks gracefully.',
    doc: 'performance',
  ),
  LandingFeature(
    icon: LucideIcons.activity,
    title: 'Events and monitoring',
    details:
        'A stream of sync events for UI feedback — progress, conflicts, '
        'errors. Build sync indicators and retry buttons with ease.',
    doc: 'events-exceptions',
  ),
  LandingFeature(
    icon: LucideIcons.scale,
    title: 'Free and open source',
    details:
        'MIT license, no usage limits, no SaaS fees. Your data, your server, '
        'your rules.',
    doc: 'comparison',
  ),
];

/// How a sync goes, in four steps: the old site's diagram, as the design
/// prints it.
const landingSteps = [
  (
    'Write locally',
    'Every write lands in the drift database at once — the app never waits '
        'for the network to show it.',
  ),
  (
    'Queue to the outbox',
    'The same transaction queues the change, and says which fields it '
        'touched.',
  ),
  (
    'Push when online',
    'A sync sends the queue in order, retrying what the network dropped '
        'without counting it against the change.',
  ),
  (
    'Pull and resolve',
    'Then it pulls what other devices did; where both changed a row, the '
        "table's strategy settles it, field by field.",
  ),
];

/// The install line, as a shell would take it.
const landingInstall =
    'flutter pub add offline_first_sync_drift offline_first_sync_drift_rest '
    'drift dev:drift_dev dev:build_runner';

/// One package of the family, as its card shows it.
final class LandingPackage {
  const new({
    required this.name,
    required this.version,
    required this.summary,
    required this.snippet,
    required this.doc,
    this.companion,
  });

  final String name;
  final String version;
  final String summary;

  /// From the package's README.
  final String snippet;

  /// The guide that starts with it.
  final String doc;

  /// A package that goes with it, named on the card.
  final String? companion;
}

const landingPackages = [
  LandingPackage(
    name: 'offline_first_sync_drift',
    version: '0.3.0',
    companion: 'offline_first_sync_drift_rest 0.2.2 — the REST transport',
    summary:
        'Local cache on drift, an outbox, and a sync engine that pushes, pulls '
        'and resolves conflicts per table.',
    doc: 'quick-start',
    snippet: '''final transport = RestTransport(
  base: Uri.parse('https://api.example.com'),
  token: () async => 'Bearer \${await getToken()}',
);

final engine = SyncEngine(
  db: database,
  transport: transport,
  tables: [todoSync],
  config: const SyncConfig(
    conflictStrategy: ConflictStrategy.autoPreserve,
  ),
);

await engine.sync();''',
  ),
  LandingPackage(
    name: 'search_engine',
    version: '0.3.0',
    summary:
        'Full-text search over the tables the app already has, kept up to '
        'date by the database itself.',
    doc: 'search-engine',
    snippet: '''// One include, one mixin, one engine.
final search = SearchEngine(
  db: db,
  tables: [db.projectNotes],
);
await search.start(userId: uid);

final results = await search.search(
  const SearchQuery(text: 'rhubarb'),
);''',
  ),
  LandingPackage(
    name: 'sync_socket_wake_listener',
    version: '0.2.0',
    summary:
        'Wakes the sync engine when the server says a kind changed, when the '
        'app comes back on screen, and when the network returns.',
    doc: 'flutter-integration',
    snippet: '''final live = SocketWakeListener<AppDatabase>.channel(
  channel: WebSocketWakeChannel(
    url: Uri.parse('wss://api.example.com/ws'),
    parse: (message) {
      final frame = jsonDecode(message! as String);
      return frame['type'] == 'changed'
          ? WakeMessage(frame['kind'] as String)
          : null;
    },
  ),
  engine: engine,
);
await live.start();''',
  ),
];

/// The quick start's three files, as the old site's code group had them —
/// with today's versions and the `build.yaml` that is required, not
/// optional. Each: its name, its language, its content.
const landingQuickStart = [
  (
    'pubspec.yaml',
    'yaml',
    '''dependencies:
  offline_first_sync_drift: ^0.3.0
  offline_first_sync_drift_rest: ^0.2.2
  drift: ^2.35.0

dev_dependencies:
  drift_dev: ^2.35.0
  build_runner: ^2.16.1''',
  ),
  (
    'build.yaml',
    'yaml',
    '''targets:
  \$default:
    builders:
      drift_dev:
        enabled: false
      drift_dev:analyzer:
        enabled: true
        options: &options
          store_date_time_values_as_text: true
      drift_dev:modular:
        enabled: true
        options: *options''',
  ),
  (
    'main.dart',
    'dart',
    '''// Read locally — instant, works offline.
final todos = await db.select(db.todos).get();

// Write and enqueue in one step.
final writer = db.syncWriter().forTable(todoSync);
await writer.insertAndEnqueue(todo);

// Update: say which fields changed, so a conflict merges them.
await writer.replaceAndEnqueue(
  existing.copyWith(title: 'New title'),
  baseUpdatedAt: existing.updatedAt,
  changedFields: {'title'},
);

// Push and pull when ready.
await engine.sync();''',
  ),
];

/// The old site's picture of field-level merging.
const landingMerge = '''Local change:  {mood: 5, notes: "My notes"}   (changedFields: {mood, notes})
Server state:  {mood: 3, energy: 7, notes: "Old"}
───────────────────────────────────────────────
autoPreserve:  {mood: 5, energy: 7, notes: "My notes"}
               ↑ local   ↑ server   ↑ local''';
