import 'package:equatable/equatable.dart';
import 'package:talker/talker.dart' show LogLevel;

/// How far back the log is looked at.
enum LogsSince {
  /// The last five minutes.
  minutes5('5m', 'Last 5 min', Duration(minutes: 5)),

  /// The last hour.
  hour('1h', 'Last hour', Duration(hours: 1)),

  /// Since the app started this time.
  session('session', 'This session', null),

  /// Everything the log keeps.
  all('all', 'All', null);

  const new(this.code, this.label, this.window);

  /// How the URL says it.
  final String code;

  /// How a chip says it.
  final String label;

  /// How long before now, for the windows that slide with the clock.
  final Duration? window;

  /// The earliest moment this range takes in: [window] before [now], or
  /// the start of the session, or no limit.
  DateTime? from({required DateTime now, required DateTime sessionStart}) =>
      switch (this) {
        LogsSince.all => null,
        LogsSince.session => sessionStart,
        _ => now.subtract(window!),
      };
}

/// Which way the lines are listed. Either way the log is read from the
/// newest line back, a page at a time; the order is how the lines read.
enum LogsOrder {
  /// The last line first — the default.
  newest,

  /// In the order they were written, the last one at the bottom — a tail.
  oldest,
}

/// The log's levels, most severe first: the order of the level chips.
const logLevels = [
  LogLevel.critical,
  LogLevel.error,
  LogLevel.warning,
  LogLevel.info,
  LogLevel.debug,
  LogLevel.verbose,
];

/// What `/logs` shows, as its URL says it — the logs route's query codec
/// (ire's `ProjectFilter`): read from the route's query parameters with
/// [fromQueries], written back over them with [applyToQueries].
///
/// `?q=` is searched for, `#tags` in it naming a level or a type included;
/// `?levels=` and `?types=` narrow to those (every one when empty), the
/// names apart by spaces — `levels=error+warning` in the address bar — or
/// by commas; `?since=` how far back; `?order=oldest` lists them as they
/// were written; `?page=` how many pages of [pageSize] lines are shown. The
/// defaults are left out of the URL, and a key the codec does not own (a
/// sticky `?device=`) stays where it was.
final class LogsQuery extends Equatable {
  const new({
    this.text = '',
    this.levels = const {},
    this.types = const {},
    this.since = LogsSince.all,
    this.order = LogsOrder.newest,
    this.page = 1,
  });

  factory fromQueries(Map<String, String> queries) => LogsQuery(
    text: queries[textKey] ?? '',
    levels: _names(queries[levelsKey]),
    types: _names(queries[typesKey]),
    since:
        {
          for (final since in LogsSince.values) since.code: since,
        }[queries[sinceKey]] ??
        LogsSince.all,
    order: LogsOrder.values.asNameMap()[queries[orderKey]] ?? LogsOrder.newest,
    page: switch (int.tryParse(queries[pageKey] ?? '')) {
      final page? when page > 1 => page,
      _ => 1,
    },
  );

  static const textKey = 'q';
  static const levelsKey = 'levels';
  static const typesKey = 'types';
  static const sinceKey = 'since';
  static const orderKey = 'order';
  static const pageKey = 'page';

  /// How many lines a page holds.
  static const pageSize = 100;

  final String text;

  /// `LogLevel` names; none means every level.
  final Set<String> levels;

  /// Types; none means every type.
  final Set<String> types;
  final LogsSince since;
  final LogsOrder order;

  /// How many pages are shown, from 1.
  final int page;

  /// How many lines are read: [page] pages.
  int get limit => page * pageSize;

  /// Whether anything but the text narrows what is shown.
  bool get isFiltered =>
      levels.isNotEmpty || types.isNotEmpty || since != LogsSince.all;

  /// [base] with this query over it: its own keys, the defaults left out,
  /// and every other key where it was.
  Map<String, String> applyToQueries(Map<String, String> base) {
    final next = {...base}
      ..remove(textKey)
      ..remove(levelsKey)
      ..remove(typesKey)
      ..remove(sinceKey)
      ..remove(orderKey)
      ..remove(pageKey);
    if (text.isNotEmpty) next[textKey] = text;
    if (levels.isNotEmpty) {
      next[levelsKey] = [
        for (final level in logLevels)
          if (levels.contains(level.name)) level.name,
        for (final other in levels.toList()..sort())
          if (!logLevels.any((level) => level.name == other)) other,
      ].join(' ');
    }
    if (types.isNotEmpty) next[typesKey] = (types.toList()..sort()).join(' ');
    if (since != LogsSince.all) next[sinceKey] = since.code;
    if (order != LogsOrder.newest) next[orderKey] = order.name;
    if (page > 1) next[pageKey] = '$page';
    return next;
  }

  /// The same filters on the first page — what a change of search or
  /// filter starts from.
  LogsQuery copyWith({
    String? text,
    Set<String>? levels,
    Set<String>? types,
    LogsSince? since,
    LogsOrder? order,
    int? page,
  }) => LogsQuery(
    text: text ?? this.text,
    levels: levels ?? this.levels,
    types: types ?? this.types,
    since: since ?? this.since,
    order: order ?? this.order,
    page: page ?? this.page,
  );

  /// With [level] picked if it was not, and not if it was.
  LogsQuery toggleLevel(String level) =>
      copyWith(levels: _toggled(levels, level), page: 1);

  /// With [type] picked if it was not, and not if it was.
  LogsQuery toggleType(String type) =>
      copyWith(types: _toggled(types, type), page: 1);

  static Set<String> _toggled(Set<String> set, String value) =>
      set.contains(value) ? ({...set}..remove(value)) : {...set, value};

  static Set<String> _names(String? list) => {
    for (final name in (list ?? '').split(_apart))
      if (name.isNotEmpty) name,
  };

  static final _apart = RegExp(r'[\s,]+');

  @override
  List<Object?> get props => [
    text,
    {...levels}.toList()..sort(),
    {...types}.toList()..sort(),
    since,
    order,
    page,
  ];
}
