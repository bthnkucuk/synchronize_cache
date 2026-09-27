import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/note.dart';
import '../../models/todo.dart';
import '../../repositories/note_repository.dart';
import '../../repositories/todo_repository.dart';
import '../../scenarios/sync_scenarios.dart';
import '../../scenarios/user_scenarios.dart';
import '../../services/lab_actions.dart';
import '../../services/sync_service.dart';
import '../widgets/experiment_card.dart';
import 'scenarios_screen.dart';

/// Edge cases you can trigger by hand, one card each.
///
/// The automated "Sync scenarios" screen proves the library behaves; this
/// screen lets you *watch* it behave, which is a different kind of
/// understanding. Every card names what must not happen, because in sync
/// that is usually the interesting part: nothing is lost, nothing is sent
/// twice, nothing gets parked because the network was down.
class LabScreen extends StatefulWidget {
  const LabScreen({super.key});

  @override
  State<LabScreen> createState() => _LabScreenState();
}

class _LabScreenState extends State<LabScreen> {
  /// What the server has armed for this user, as `GET /simulate/state` last
  /// said. The ARMED badges show this, not what this screen remembers having
  /// asked for: syncs use the slots up, another tab of the same user may arm
  /// or disarm them, and a reload forgets whatever a screen knew.
  ArmedSimulations _server = ArmedSimulations.none;

  late final SyncService _sync = context.read<SyncService>();
  LastSyncSummary? _seenSync;

  @override
  void initState() {
    super.initState();
    _seenSync = _sync.lastSync;
    _sync.addListener(_syncChanged);
    _refresh();
  }

  @override
  void dispose() {
    _sync.removeListener(_syncChanged);
    super.dispose();
  }

  /// A sync that finished may have used an armed slot up.
  void _syncChanged() {
    final last = _sync.lastSync;
    if (identical(last, _seenSync)) return;
    _seenSync = last;
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final armed = await _actions.armed();
      if (mounted) setState(() => _server = armed);
    } on Object {
      // The server cannot be asked: the badges keep what they last knew.
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncService>();
    final theme = Theme.of(context);

    return Scaffold(
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Arm an experiment, then use the app normally and watch the '
            'chips on each card and the sync panel.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => ScenariosScreen(
                  title: 'Sync scenarios',
                  scenarios: syncScenarios,
                  wipe: wipeScenarioDatabase,
                ),
              ),
            ),
            icon: const Icon(Icons.playlist_add_check),
            label: const Text('Automated sync scenarios'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => ScenariosScreen(
                  title: 'User scenarios',
                  scenarios: userScenarios(),
                  // They open sessions of made-up users on a device of
                  // their own; the scratch database is not theirs.
                  wipe: (_) async {},
                ),
              ),
            ),
            icon: const Icon(Icons.people_outline),
            label: const Text('Automated user scenarios'),
          ),
          const SizedBox(height: 4),
          Text(
            'Those run by themselves, each as a user made up for it on a '
            'scratch database, and report pass or fail — nothing of yours is '
            'touched. The experiments below are the opposite: you drive '
            'them, on your real data.',
            style: theme.textTheme.bodySmall,
          ),
          const Divider(height: 28),

          ExperimentCard(
            number: 1,
            title: 'No connection',
            doThis:
                'Switch the connection off, then add or edit a todo and '
                'press Send now.',
            youShouldSee:
                'The item is chipped "Only on this device" or "Changes not '
                'sent yet", then "Waiting to retry" once Send now has tried; '
                'the pending count grows, and the reason says "No connection '
                'to the server". Live updates say "reconnecting…", and no '
                'sign-in or attachment download gets out either — only these '
                'buttons do: they are the other device. Switch the '
                'connection back on and press Send now: everything goes.',
            mustNotHappen:
                'Nothing may be lost, and attempts must stay at 0 — a dead '
                'network is not the item\'s fault, so it must never become '
                'stuck.',
            armed: !sync.networkSwitch.online,
            control: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: !sync.networkSwitch.online,
              onChanged: (value) =>
                  setState(() => sync.networkSwitch.online = !value),
              title: Text(
                sync.networkSwitch.online
                    ? 'Connection is on'
                    : 'Connection is off',
              ),
            ),
          ),

          ExperimentCard(
            number: 2,
            title: 'Sign-in expired (401)',
            doThis:
                'Arm it, then edit something and press Send now a few times.',
            youShouldSee:
                'The chip says "Waiting to retry" and the reason reads '
                '"Your sign-in has expired".',
            mustNotHappen:
                'The item must never become stuck: an expired token is the '
                'session\'s problem, not the item\'s.',
            armed: _server.failsWrites(401),
            control: _ArmButton(
              label: 'Arm 6 failing writes (401)',
              armed: _server.failsWrites(401),
              onArm: () => _arm(() => _actions.failWrites(status: 401)),
              onDisarm: () => _disarm(_actions.stopFailingWrites),
            ),
          ),

          ExperimentCard(
            number: 3,
            title: 'Server down (503)',
            doThis: 'Arm it, then edit something and press Send now.',
            youShouldSee:
                'The chip says "Waiting to retry" and the reason reads '
                '"The server is having trouble (HTTP 503)".',
            mustNotHappen:
                'Attempts must stay at 0 and the queue must survive — an '
                'outage must not eat anybody\'s work.',
            armed: _server.failsWrites(503),
            control: _ArmButton(
              label: 'Arm 6 failing writes (503)',
              armed: _server.failsWrites(503),
              onArm: () => _arm(() => _actions.failWrites(status: 503)),
              onDisarm: () => _disarm(_actions.stopFailingWrites),
            ),
          ),

          ExperimentCard(
            number: 4,
            title: 'The server rejects one item (422)',
            doThis:
                'Poison the first todo, then edit it and press Send now five '
                'times. Edit a different todo in between.',
            youShouldSee:
                'After five attempts only the poisoned todo is "Stuck", with '
                'the server\'s message. Retry and Discard change both work '
                'from its chip.',
            mustNotHappen:
                'Everything else must keep syncing — one bad item may not '
                'block the queue.',
            armed: _server.poisonedId != null,
            control: _server.poisonedId == null
                ? _Buttons(
                    children: [
                      FilledButton.tonal(
                        onPressed: () => _poisonFirstTodo(),
                        child: const Text('Poison the first todo'),
                      ),
                    ],
                  )
                : _Buttons(
                    children: [
                      OutlinedButton(
                        onPressed: () => _disarm(_actions.stopFailingWrites),
                        child: const Text('Stop rejecting it'),
                      ),
                    ],
                  ),
          ),

          ExperimentCard(
            number: 5,
            title: 'Edited on another device',
            doThis:
                'Press one of the buttons, then edit the same item here and '
                'press Send now.',
            youShouldSee:
                'A todo opens the conflict dialog and waits for you. A note '
                'merges by itself — the sync log names which field came from '
                'which device.',
            mustNotHappen:
                'Neither version may be dropped silently, and a note must '
                'not stop to ask.',
            control: _Buttons(
              children: [
                FilledButton.tonal(
                  onPressed: () => _editFirstTodoElsewhere(),
                  child: const Text('Another device edits a todo'),
                ),
                FilledButton.tonal(
                  onPressed: () => _editFirstNoteElsewhere(),
                  child: const Text('Another device edits a note'),
                ),
              ],
            ),
          ),

          ExperimentCard(
            number: 6,
            title: 'Deleted on another device',
            doThis: 'Press the button, then press Get changes.',
            youShouldSee:
                'The item disappears from this device — the pull brought a '
                'tombstone, not an empty answer.',
            mustNotHappen:
                'It must not quietly stay in the list, and it must not come '
                'back at the next sync.',
            control: _Buttons(
              children: [
                FilledButton.tonal(
                  onPressed: () => _deleteFirstTodoElsewhere(),
                  child: const Text('Another device deletes a todo'),
                ),
              ],
            ),
          ),

          ExperimentCard(
            number: 7,
            title: 'Two quick edits before a sync',
            doThis:
                'Press the button: it edits the first todo twice in a row '
                'without syncing in between, then sends.',
            youShouldSee:
                'Both edits are accepted and the final text is the second '
                'one.',
            mustNotHappen:
                'You must never conflict with yourself — the app stamps a '
                'new updatedAt on every edit, but the base it sends is the '
                'version the server gave back.',
            control: _Buttons(
              children: [
                FilledButton.tonal(
                  onPressed: () => _twoQuickEdits(),
                  child: const Text('Edit twice, then send'),
                ),
              ],
            ),
          ),

          ExperimentCard(
            number: 8,
            title: 'Slow server',
            doThis: 'Arm it, then press Sync now and keep using the app.',
            youShouldSee:
                'The app stays usable and the request gives up after the '
                'transport timeout instead of waiting for the server.',
            mustNotHappen:
                'The UI must not freeze, and sync must not hang forever.',
            armed: _server.delaysSync,
            control: _ArmButton(
              label: 'Make the next request take 6 s',
              armed: _server.delaysSync,
              onArm: () => _arm(_actions.delayNextRequest),
              // The delay, not the failing writes: this used to disarm
              // `fail_writes` and leave the slow server armed.
              onDisarm: () => _disarm(_actions.stopDelaying),
            ),
          ),

          ExperimentCard(
            number: 9,
            title: 'Delete here what another device just edited',
            doThis:
                'Press the button: another device edits the first todo, then '
                'this device deletes it. Press Send now.',
            youShouldSee:
                'The conflict dialog asks whether to delete anyway or keep '
                'the other device\'s version. Notes answer this one by '
                'themselves: the edit wins and the note comes back.',
            mustNotHappen:
                'The delete must not go through silently, and it must not '
                'sit in the queue forever without ever asking.',
            control: _Buttons(
              children: [
                FilledButton.tonal(
                  onPressed: () => _deleteWhatWasEdited(),
                  child: const Text('Edit elsewhere, delete here'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  LabActions get _actions => context.read<LabActions>();

  Future<void> _arm(Future<void> Function() action) async {
    await _run(action, 'Armed');
    await _refresh();
  }

  Future<void> _disarm(Future<void> Function() action) async {
    await _run(action, 'Disarmed');
    await _refresh();
  }

  Future<void> _poisonFirstTodo() async {
    final todo = await _firstTodo();
    if (todo == null || !mounted) return;
    await _run(
      () => _actions.failWrites(status: 422, requests: 100, entityId: todo.id),
      'The server will now reject "${todo.title}"',
    );
    await _refresh();
  }

  Future<void> _editFirstTodoElsewhere() async {
    final todo = await _firstTodo();
    if (todo == null || !mounted) return;
    await _run(
      () => _actions.editTodoElsewhere(todo.id),
      'Another device changed the priority of "${todo.title}"',
    );
  }

  Future<void> _editFirstNoteElsewhere() async {
    final note = await _firstNote();
    if (note == null || !mounted) return;
    await _run(
      () => _actions.editNoteElsewhere(
        note.id,
        body: 'Added by another device at ${TimeOfDay.now().format(context)}',
      ),
      'Another device changed the body of "${note.title}"',
    );
  }

  Future<void> _deleteFirstTodoElsewhere() async {
    final todo = await _firstTodo();
    if (todo == null || !mounted) return;
    await _run(
      () => _actions.deleteElsewhere('todos', todo.id),
      'Another device deleted "${todo.title}" — press Get changes',
    );
  }

  Future<void> _twoQuickEdits() async {
    final repo = context.read<TodoRepository>();
    final sync = context.read<SyncService>();
    var todo = await _firstTodo();
    if (todo == null || !mounted) return;

    // Two edits with no sync in between. The second one is based on the
    // first one's local row, but the *base* sent to the server is still the
    // version the server last returned — which is why this is not a
    // conflict with yourself.
    final original = todo.title;
    todo = await repo.update(todo, title: '$original (1)');
    await repo.update(todo, title: '$original (2)');
    await _run(sync.sendNow, 'Both edits sent');
  }

  Future<void> _deleteWhatWasEdited() async {
    final repo = context.read<TodoRepository>();
    final todo = await _firstTodo();
    if (todo == null || !mounted) return;

    await _run(() async {
      await _actions.editTodoElsewhere(todo.id, priority: 1);
      await repo.delete(todo);
    }, 'Edited elsewhere and deleted here — press Send now');
  }

  Future<Todo?> _firstTodo() async {
    final todos = await context.read<TodoRepository>().getAll();
    if (todos.isEmpty) {
      _say('Add a todo first, and sync it.');
      return null;
    }
    return todos.first;
  }

  Future<Note?> _firstNote() async {
    final notes = await context.read<NoteRepository>().getAll();
    if (notes.isEmpty) {
      _say('Add a note first, and sync it.');
      return null;
    }
    return notes.first;
  }

  Future<void> _run(Future<void> Function() action, String message) async {
    // Grab the messenger before awaiting: afterwards this State may be gone.
    final messenger = mounted ? ScaffoldMessenger.of(context) : null;
    try {
      await action();
      messenger?.showSnackBar(SnackBar(content: Text(message)));
    } on Object catch (error) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Could not do that: $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }
}

class _ArmButton extends StatelessWidget {
  const _ArmButton({
    required this.label,
    required this.armed,
    required this.onArm,
    required this.onDisarm,
  });

  final String label;
  final bool armed;
  final Future<void> Function() onArm;
  final Future<void> Function() onDisarm;

  @override
  Widget build(BuildContext context) => _Buttons(
    children: [
      if (armed)
        OutlinedButton(onPressed: onDisarm, child: const Text('Disarm'))
      else
        FilledButton.tonal(onPressed: onArm, child: Text(label)),
    ],
  );
}

class _Buttons extends StatelessWidget {
  const _Buttons({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 8, runSpacing: 8, children: children);
}
