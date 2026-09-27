import 'package:flutter/material.dart';
import 'package:search_engine/search_engine.dart';

import '../../search/app_search.dart';
import '../../search/search_lab_data.dart';

/// Writes one row by hand and measures how long it takes to become findable.
///
/// Nothing here asks the engine to index: the row is written with plain
/// drift, and the card then repeats the same query a user would type until
/// the row answers it. The number therefore includes everything — the
/// trigger, `SearchConfig.debounce`, the batch, the FTS5 write — which is
/// what "searchable after N ms" has to mean to be worth anything.
class LabNewItemCard extends StatefulWidget {
  const LabNewItemCard({
    required this.data,
    required this.search,
    this.enabled = true,
    super.key,
  });

  final SearchLabData data;
  final AppSearch search;
  final bool enabled;

  /// How long to keep asking before giving up.
  static const timeout = Duration(seconds: 10);

  @override
  State<LabNewItemCard> createState() => _LabNewItemCardState();
}

class _LabNewItemCardState extends State<LabNewItemCard> {
  final _title = TextEditingController(text: 'Öykü Şahin');
  final _body = TextEditingController(text: 'zeplin hakkında kısa bir not');
  String _kind = 'messages';
  String _channel = labChannels.first;
  String? _result;
  bool _running = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  /// The shortest word the trigram index can match. Shorter queries are
  /// answered by the engine's `LIKE` fallback, which reads titles only —
  /// which would make this card measure the wrong thing.
  static const _shortestIndexedWord = 3;

  /// The word the card searches for: the first one long enough for the
  /// trigram index, preferring the body because that is where a distinctive
  /// word usually is.
  static String? _probeWord(String body, String title) {
    for (final source in [body, title]) {
      for (final word in source.split(RegExp(r'\s+'))) {
        if (word.length >= _shortestIndexedWord) return word;
      }
    }
    return null;
  }

  Future<void> _add() async {
    final probe = _probeWord(_body.text, _title.text);
    if (probe == null) {
      setState(
        () => _result =
            'Type a word of at least $_shortestIndexedWord letters — a '
            'shorter one is answered from the titles instead of the index, '
            'which is not what this card is measuring.',
      );
      return;
    }

    setState(() {
      _running = true;
      _result = null;
    });

    final watch = Stopwatch()..start();
    final id = await widget.data.addOne(
      kind: _kind,
      title: _title.text,
      body: _body.text,
      channel: _channel,
    );

    Duration? found;
    while (watch.elapsed < LabNewItemCard.timeout) {
      final results = await widget.search.search(
        SearchQuery(text: probe, kinds: {_kind}),
      );
      if (results.hits.any((hit) => hit.id == id)) {
        found = watch.elapsed;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    if (!mounted) return;
    setState(() {
      _running = false;
      _result = found == null
          ? 'Still not searchable after ${LabNewItemCard.timeout.inSeconds} s '
                '— something is wrong.'
          : 'Searchable after ${found.inMilliseconds} ms, searching for '
                '"$probe". Most of that is '
                'SearchConfig.debounce (${widget.search.debounce.inMilliseconds} ms), '
                'which is there so a burst of writes is indexed once.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = widget.enabled && !_running;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Add one item', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Write a single row and watch how long it takes to turn up in '
              'a search. Nobody tells the index about it.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                DropdownButton<String>(
                  value: _kind,
                  items: [
                    for (final kind in labKinds)
                      DropdownMenuItem(value: kind, child: Text(kind)),
                  ],
                  onChanged: enabled
                      ? (kind) => setState(() => _kind = kind ?? _kind)
                      : null,
                ),
                const SizedBox(width: 16),
                if (_kind == 'messages')
                  DropdownButton<String>(
                    value: _channel,
                    items: [
                      for (final channel in labChannels)
                        DropdownMenuItem(
                          value: channel,
                          child: Text('#$channel'),
                        ),
                    ],
                    onChanged: enabled
                        ? (channel) =>
                              setState(() => _channel = channel ?? _channel)
                        : null,
                  ),
              ],
            ),
            TextField(
              controller: _title,
              enabled: enabled,
              decoration: InputDecoration(labelText: _titleLabel),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _body,
              enabled: enabled,
              decoration: const InputDecoration(labelText: 'Text'),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: enabled ? _add : null,
              child: const Text('Add it and time it'),
            ),
            if (_result case final result?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(result, style: theme.textTheme.bodyMedium),
              ),
          ],
        ),
      ),
    );
  }

  String get _titleLabel => switch (_kind) {
    'quotes' => 'Author',
    'messages' => 'Sender',
    _ => 'Title',
  };
}
