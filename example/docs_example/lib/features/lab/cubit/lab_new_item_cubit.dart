import 'dart:async';

import 'package:bloc_signals/bloc_signals.dart';
import 'package:docs_example/features/lab/data/search_lab_data.dart';
import 'package:docs_example/features/search/data/app_search.dart';
import 'package:flutter/widgets.dart';
import 'package:search_engine/search_engine.dart';
import 'package:signals_core/signals_core.dart' show SignalOptions;

/// The "Add one item" form: the kind and the channel picked, whether the
/// row is being timed, and what the timing came to.
@immutable
final class LabNewItemState {
  const new({
    this.kind = 'messages',
    this.channel = 'duyurular',
    this.running = false,
    this.result,
    this.found = false,
  });

  /// One of [labKinds].
  final String kind;

  /// The channel of a message, one of [labChannels].
  final String channel;

  /// Whether the row is written and being looked for.
  final bool running;

  /// What the last try came to, in words.
  final String? result;

  /// Whether the last try found the row.
  final bool found;

  /// What the title field is called for [kind].
  String get titleLabel => switch (kind) {
    'quotes' => 'Author',
    'messages' => 'Sender',
    _ => 'Title',
  };

  LabNewItemState copyWith({
    String? kind,
    String? channel,
    bool? running,
    String? result,
    bool? found,
  }) => LabNewItemState(
    kind: kind ?? this.kind,
    channel: channel ?? this.channel,
    running: running ?? this.running,
    result: result ?? this.result,
    found: found ?? this.found,
  );

  @override
  bool operator ==(Object other) =>
      other is LabNewItemState &&
      other.kind == kind &&
      other.channel == channel &&
      other.running == running &&
      other.result == result &&
      other.found == found;

  @override
  int get hashCode => Object.hash(kind, channel, running, result, found);
}

/// Writes one row by hand and measures how long it takes to become
/// findable — the earlier demo's `LabNewItemCard`, behind a sheet route.
///
/// Nothing here asks the engine to index: the row is written with plain
/// drift, and the cubit then repeats the query a user would type until the
/// row answers it. The number therefore includes everything — the trigger,
/// `SearchConfig.indexDebounce`, the batch, the FTS5 write — which is what
/// "searchable after N ms" has to mean to be worth anything. The fields'
/// controllers live here, closed with the sheet.
final class LabNewItemCubit extends CubitSignal<LabNewItemState> {
  new({
    required this._data,
    required this._search,
    this.timeout = const Duration(seconds: 10),
  }) : super(
         initialState: const LabNewItemState(),
         options: const SignalOptions(name: 'LabNewItemCubit'),
       );

  final SearchLabData _data;
  final AppSearch _search;

  /// How long to keep asking before giving up.
  final Duration timeout;

  final title = TextEditingController(text: 'Öykü Şahin');
  final body = TextEditingController(text: 'zeplin hakkında kısa bir not');

  /// The shortest word the trigram index can match. A shorter query is not
  /// run at all, which would make this measure the wrong thing.
  static const shortestIndexedWord = 3;

  void setKind(String kind) {
    if (!isClosed && !value.running) emit(value.copyWith(kind: kind));
  }

  void setChannel(String channel) {
    if (!isClosed && !value.running) emit(value.copyWith(channel: channel));
  }

  /// The word to search for: the first one long enough for the index,
  /// preferring the text, where a distinctive word usually is.
  static String? probeWord(String body, String title) {
    for (final source in [body, title]) {
      for (final word in source.split(RegExp(r'\s+'))) {
        if (word.length >= shortestIndexedWord) return word;
      }
    }
    return null;
  }

  /// Writes the row, then searches for it until it answers.
  Future<void> addAndTime() async {
    if (isClosed || value.running) return;
    final probe = probeWord(body.text, title.text);
    if (probe == null) {
      emit(
        value.copyWith(
          found: false,
          result:
              'Type a word of at least $shortestIndexedWord letters: a '
              'shorter one is not searched at all.',
        ),
      );
      return;
    }
    final kind = value.kind;
    emit(value.copyWith(running: true));

    final watch = Stopwatch()..start();
    Duration? found;
    try {
      final id = await _data.addOne(
        kind: kind,
        title: title.text,
        body: body.text,
        channel: value.channel,
      );
      while (!isClosed && watch.elapsed < timeout) {
        final results = await _search.search(
          SearchQuery(text: probe, kinds: {kind}),
        );
        if (results.hits.any((hit) => hit.id == id)) {
          found = watch.elapsed;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    } on Object catch (error) {
      if (!isClosed) {
        emit(
          value.copyWith(
            running: false,
            found: false,
            result: 'Not written: $error',
          ),
        );
      }
      return;
    }
    if (isClosed) return;
    emit(
      value.copyWith(
        running: false,
        found: found != null,
        result: found == null
            ? 'Still not searchable after ${timeout.inSeconds} s — something '
                  'is wrong.'
            : 'Searchable after ${found.inMilliseconds} ms, searching for '
                  '"$probe". Most of that is SearchConfig.indexDebounce '
                  '(${_search.debounce.inMilliseconds} ms), which is there so '
                  'a burst of writes is indexed once.',
      ),
    );
  }

  @override
  Future<void> close() async {
    if (isClosed) return;
    title.dispose();
    body.dispose();
    await super.close();
  }
}
