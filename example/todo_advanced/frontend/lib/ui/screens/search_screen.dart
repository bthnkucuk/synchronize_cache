import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:search_engine/search_engine.dart';

import '../../search/app_search.dart';
import '../../search/paged_results.dart';
import '../../search/search_lab_data.dart';
import '../widgets/lab_generator_bar.dart';
import '../widgets/search_hit_tile.dart';
import 'search_lab_screen.dart';

/// The shortest word the index can match, mirroring
/// `SearchConfig.minQueryLength`.
///
/// A query whose words are all shorter is not run at all — the engine says
/// so with `SearchResults.tooShort`, without touching the database. This app
/// does not turn on the `LIKE` fallback for those: it reads a different set
/// of columns and would quietly answer a different question.
const minQueryLength = 3;

/// The kinds this app indexes, with the label and the icon of each.
const searchKinds = [
  (kind: 'todos', label: 'Todos', icon: Icons.check_box_outlined),
  (kind: 'notes', label: 'Notes', icon: Icons.sticky_note_2_outlined),
  (kind: 'articles', label: 'Articles', icon: Icons.article_outlined),
  (kind: 'quotes', label: 'Quotes', icon: Icons.format_quote_outlined),
  (kind: 'messages', label: 'Messages', icon: Icons.forum_outlined),
];

/// One search box over every kind in the app.
///
/// The index is FTS5 inside the same SQLite file, so it works offline and
/// keeps up on its own: a row that arrives through a pull from another
/// device shows up here without a restart, and so does a row the Search lab
/// wrote a moment ago.
///
/// Every kind has its own index table, so selecting a chip is not a filter
/// over everything — it is a search of that kind alone, and stays fast
/// however much else is indexed.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();

  /// What the user has typed, as a stream — this is what the engine's
  /// `results()` takes: it debounces it, drops the answers of queries that
  /// have been typed past, and answers an empty field at once.
  final _typed = StreamController<String>.broadcast();

  Set<String>? _kinds;
  String? _scope;
  SearchSort _sort = SearchSort.relevance;

  /// What is on screen: the page the stream produced plus the ones "Show
  /// more" fetched. A new answer from the stream replaces the lot, which is
  /// what makes typing start again from page one.
  PagedResults? _paged;
  bool _loadingMore = false;
  StreamSubscription<SearchResults>? _subscription;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => _typed.add(_controller.text));
    _listen();
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_typed.close());
    _controller.dispose();
    super.dispose();
  }

  /// Subscribes to the engine's answers for the query as it stands.
  void _listen() {
    unawaited(_subscription?.cancel());
    _paged = null;
    _subscription = context
        .read<AppSearch>()
        .results(
          // The current text first, so a changed chip re-runs what is in the
          // box instead of waiting for the next keystroke.
          _typed.stream.startingWith(_controller.text),
          kinds: _kinds,
          scope: _scope,
          sort: _sort,
        )
        .listen((results) {
          if (!mounted) return;
          setState(() {
            _paged = PagedResults(first: results);
            _loadingMore = false;
          });
        });
  }

  void _update({
    Set<String>? kinds,
    String? scope,
    bool clearScope = false,
    SearchSort? sort,
  }) {
    setState(() {
      _kinds = kinds ?? _kinds;
      _scope = clearScope ? null : (scope ?? _scope);
      _sort = sort ?? _sort;
      _listen();
    });
  }

  /// Fetches the page after the last one and appends it.
  Future<void> _showMore() async {
    final paged = _paged;
    if (paged == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    final next = await context.read<AppSearch>().search(paged.nextQuery);
    if (!mounted) return;
    setState(() {
      // Only if nothing newer has arrived from the stream meanwhile.
      if (identical(_paged, paged)) _paged = paged.followedBy(next);
      _loadingMore = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final messagesOnly = _kinds?.contains('messages') ?? false;

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    autocorrect: false,
                    decoration: InputDecoration(
                      hintText: 'Search everything on this device',
                      prefixIcon: const Icon(Icons.search),
                      border: const OutlineInputBorder(),
                      suffixIcon: _controller.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.clear),
                              tooltip: 'Clear',
                              onPressed: _controller.clear,
                            ),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  icon: const Icon(Icons.science_outlined),
                  tooltip: 'Search lab',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const SearchLabScreen(),
                    ),
                  ),
                ),
              ],
            ),
          ),

          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('Everything'),
                  selected: _kinds == null,
                  onSelected: (_) => setState(() {
                    _kinds = null;
                    _scope = null;
                    _listen();
                  }),
                ),
                for (final entry in searchKinds)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: ChoiceChip(
                      avatar: Icon(entry.icon, size: 18),
                      label: Text(entry.label),
                      selected: _kinds?.contains(entry.kind) ?? false,
                      onSelected: (_) => _update(
                        kinds: {entry.kind},
                        clearScope: entry.kind != 'messages',
                      ),
                    ),
                  ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                SegmentedButton<SearchSort>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(
                      value: SearchSort.relevance,
                      label: Text('Best match'),
                    ),
                    ButtonSegment(
                      value: SearchSort.recency,
                      label: Text('Newest'),
                    ),
                  ],
                  selected: {_sort},
                  onSelectionChanged: (selected) =>
                      _update(sort: selected.first),
                ),
                const Spacer(),
                if (messagesOnly)
                  DropdownButton<String?>(
                    value: _scope,
                    hint: const Text('Any channel'),
                    items: [
                      const DropdownMenuItem(child: Text('Any channel')),
                      for (final channel in labChannels)
                        DropdownMenuItem(
                          value: channel,
                          child: Text('#$channel'),
                        ),
                    ],
                    onChanged: (channel) => channel == null
                        ? _update(clearScope: true)
                        : _update(scope: channel),
                  ),
              ],
            ),
          ),

          // The sizes sit here, not only in the lab: filling the index is
          // only interesting if you can type a query straight afterwards and
          // feel what changed.
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: LabGeneratorBar(dense: true),
          ),

          const SizedBox(height: 8),

          Expanded(
            child: Column(
              children: [
                _Status(results: _paged),
                const Divider(height: 16),
                Expanded(
                  child: _Results(
                    results: _paged,
                    grouped: _kinds == null,
                    loadingMore: _loadingMore,
                    onShowMore: _showMore,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The line between the query and the results: how many, how long it took,
/// and whether the index could match the query at all.
class _Status extends StatelessWidget {
  const _Status({required this.results});

  final PagedResults? results;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = this.results;

    if (results == null || results.query.text.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('Type to search', style: theme.textTheme.bodySmall),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          results.tooShort
              ? 'Type at least $minQueryLength characters'
              : '${_count(results.total)} '
                    '${results.total == 1 ? 'result' : 'results'} · '
                    '${results.took.inMicroseconds / 1000} ms'
                    // What is on screen, because a limit that counts per
                    // kind means "51,024 results" and twenty tiles would
                    // otherwise look like a bug.
                    '${results.total == results.shown ? '' : ' · showing ${_count(results.shown)}'}',
          style: theme.textTheme.bodySmall,
        ),
      ),
    );
  }
}

/// The button that asks for the page after the last one.
///
/// One button, however many groups show it: pressing any of them fetches the
/// next page of every kind, because that is what `SearchQuery.limit` means —
/// a page is a page of each kind.
class _ShowMore extends StatelessWidget {
  const _ShowMore({
    required this.visible,
    required this.loading,
    required this.onPressed,
  });

  final bool visible;
  final bool loading;
  final Future<void> Function() onPressed;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: loading ? null : onPressed,
          child: Text(loading ? 'Loading…' : 'Show more'),
        ),
      ),
    );
  }
}

/// `51024` as `51,024`: a result count is read, not computed with.
String _count(int value) => value.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => '${match[1]},',
);

class _Results extends StatelessWidget {
  const _Results({
    required this.results,
    required this.grouped,
    required this.loadingMore,
    required this.onShowMore,
  });

  final PagedResults? results;

  /// Whether to put a header over each kind — what the engine's groups are
  /// for, and only worth it when several kinds can answer.
  final bool grouped;

  final bool loadingMore;
  final Future<void> Function() onShowMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final results = this.results;

    if (results == null || results.query.text.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Turkish letters fold both ways: "isik" finds "ışık", "igdir" '
            'finds "Iğdır", and the hit still shows the word as it was '
            'written.\n\n'
            'Add rows above to fill the index and watch what a query costs '
            'at a thousand, ten thousand and a hundred thousand.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    if (results.tooShort) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Type at least $minQueryLength characters — the index is built '
            'from three-letter sequences and has nothing shorter to match.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    if (results.isEmpty) {
      return Center(
        child: Text(
          'Nothing matches "${results.query.text}".',
          style: theme.textTheme.bodyMedium,
        ),
      );
    }

    // One flat list when only one kind can answer, and when the order is by
    // recency: the groups are only meaningful while the order is per kind.
    final flat = !grouped || results.query.sort == SearchSort.recency;
    if (flat) {
      final hits = results.hits;
      return ListView.builder(
        itemCount: hits.length + 1,
        itemBuilder: (context, index) => index < hits.length
            ? SearchHitTile(hit: hits[index])
            : _ShowMore(
                visible: results.hasMore,
                loading: loadingMore,
                onPressed: onShowMore,
              ),
      );
    }

    return ListView(
      children: [
        for (final group in results.groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              '${_labelOf(group.kind)} (${_count(group.total)})'
              '${group.hasMore ? ' — showing ${_count(group.hits.length)}' : ''}',
              style: theme.textTheme.titleSmall,
            ),
          ),
          for (final hit in group.hits) SearchHitTile(hit: hit),
          if (group.hasMore)
            _ShowMore(
              visible: true,
              loading: loadingMore,
              onPressed: onShowMore,
            ),
        ],
      ],
    );
  }

  static String _labelOf(String kind) => searchKinds
      .firstWhere(
        (entry) => entry.kind == kind,
        orElse: () => (kind: kind, label: kind, icon: Icons.help_outline),
      )
      .label;
}

extension on Stream<String> {
  /// The same stream with [first] in front of it, so a subscriber sees what
  /// is already in the text field.
  Stream<String> startingWith(String first) async* {
    yield first;
    yield* this;
  }
}
