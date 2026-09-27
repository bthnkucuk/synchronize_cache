// dart format width=80
// ignore_for_file: type=lint
import 'package:drift/drift.dart' as i0;
import 'package:docs_example/database/tables/docs.drift.dart' as i1;
import 'package:docs_example/database/tables/docs.dart' as i2;

typedef $$DocsTableCreateCompanionBuilder = i1.DocsCompanion Function({
  required String slug,
  required String title,
  required String description,
  required int position,
  required String hash,
  required DateTime updatedAt,
  i0.Value<int> rowid,
});
typedef $$DocsTableUpdateCompanionBuilder = i1.DocsCompanion Function({
  i0.Value<String> slug,
  i0.Value<String> title,
  i0.Value<String> description,
  i0.Value<int> position,
  i0.Value<String> hash,
  i0.Value<DateTime> updatedAt,
  i0.Value<int> rowid,
});

class $$DocsTableFilterComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$DocsTable> {
  $$DocsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnFilters<String> get slug => $composableBuilder(
    column: $table.slug,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<String> get hash => $composableBuilder(
    column: $table.hash,
    builder: (column) => i0.ColumnFilters(column),
  );

  i0.ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnFilters(column),
  );
}

class $$DocsTableOrderingComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$DocsTable> {
  $$DocsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.ColumnOrderings<String> get slug => $composableBuilder(
    column: $table.slug,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<String> get hash => $composableBuilder(
    column: $table.hash,
    builder: (column) => i0.ColumnOrderings(column),
  );

  i0.ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => i0.ColumnOrderings(column),
  );
}

class $$DocsTableAnnotationComposer
    extends i0.Composer<i0.GeneratedDatabase, i1.$DocsTable> {
  $$DocsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  i0.GeneratedColumn<String> get slug =>
      $composableBuilder(column: $table.slug, builder: (column) => column);

  i0.GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  i0.GeneratedColumn<String> get description => $composableBuilder(
    column: $table.description,
    builder: (column) => column,
  );

  i0.GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  i0.GeneratedColumn<String> get hash =>
      $composableBuilder(column: $table.hash, builder: (column) => column);

  i0.GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$DocsTableTableManager
    extends
        i0.RootTableManager<
          i0.GeneratedDatabase,
          i1.$DocsTable,
          i1.DocRow,
          i1.$$DocsTableFilterComposer,
          i1.$$DocsTableOrderingComposer,
          i1.$$DocsTableAnnotationComposer,
          $$DocsTableCreateCompanionBuilder,
          $$DocsTableUpdateCompanionBuilder,
          (
            i1.DocRow,
            i0.BaseReferences<i0.GeneratedDatabase, i1.$DocsTable, i1.DocRow>,
          ),
          i1.DocRow,
          i0.PrefetchHooks Function()
        > {
  $$DocsTableTableManager(i0.GeneratedDatabase db, i1.$DocsTable table)
    : super(
        i0.TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              i1.$$DocsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              i1.$$DocsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              i1.$$DocsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                i0.Value<String> slug = const i0.Value.absent(),
                i0.Value<String> title = const i0.Value.absent(),
                i0.Value<String> description = const i0.Value.absent(),
                i0.Value<int> position = const i0.Value.absent(),
                i0.Value<String> hash = const i0.Value.absent(),
                i0.Value<DateTime> updatedAt = const i0.Value.absent(),
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.DocsCompanion(
                slug: slug,
                title: title,
                description: description,
                position: position,
                hash: hash,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String slug,
                required String title,
                required String description,
                required int position,
                required String hash,
                required DateTime updatedAt,
                i0.Value<int> rowid = const i0.Value.absent(),
              }) => i1.DocsCompanion.insert(
                slug: slug,
                title: title,
                description: description,
                position: position,
                hash: hash,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<i1.$DocsTable, i1.DocRow>(table),
                  i0.BaseReferences<
                    i0.GeneratedDatabase,
                    i1.$DocsTable,
                    i1.DocRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DocsTableProcessedTableManager =
    i0.ProcessedTableManager<
      i0.GeneratedDatabase,
      i1.$DocsTable,
      i1.DocRow,
      i1.$$DocsTableFilterComposer,
      i1.$$DocsTableOrderingComposer,
      i1.$$DocsTableAnnotationComposer,
      $$DocsTableCreateCompanionBuilder,
      $$DocsTableUpdateCompanionBuilder,
      (
        i1.DocRow,
        i0.BaseReferences<i0.GeneratedDatabase, i1.$DocsTable, i1.DocRow>,
      ),
      i1.DocRow,
      i0.PrefetchHooks Function()
    >;

class $DocsTable extends i2.Docs with i0.TableInfo<$DocsTable, i1.DocRow> {
  @override
  final i0.GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocsTable(this.attachedDatabase, [this._alias]);
  static const i0.VerificationMeta _slugMeta = const i0.VerificationMeta(
    'slug',
  );
  @override
  late final i0.GeneratedColumn<String> slug = i0.GeneratedColumn<String>(
    'slug',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _titleMeta = const i0.VerificationMeta(
    'title',
  );
  @override
  late final i0.GeneratedColumn<String> title = i0.GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _descriptionMeta = const i0.VerificationMeta(
    'description',
  );
  @override
  late final i0.GeneratedColumn<String> description =
      i0.GeneratedColumn<String>(
        'description',
        aliasedName,
        false,
        type: i0.DriftSqlType.string,
        requiredDuringInsert: true,
      );
  static const i0.VerificationMeta _positionMeta = const i0.VerificationMeta(
    'position',
  );
  @override
  late final i0.GeneratedColumn<int> position = i0.GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: i0.DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _hashMeta = const i0.VerificationMeta(
    'hash',
  );
  @override
  late final i0.GeneratedColumn<String> hash = i0.GeneratedColumn<String>(
    'hash',
    aliasedName,
    false,
    type: i0.DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const i0.VerificationMeta _updatedAtMeta = const i0.VerificationMeta(
    'updatedAt',
  );
  @override
  late final i0.GeneratedColumn<DateTime> updatedAt =
      i0.GeneratedColumn<DateTime>(
        'updated_at',
        aliasedName,
        false,
        type: i0.DriftSqlType.dateTime,
        requiredDuringInsert: true,
      );
  @override
  List<i0.GeneratedColumn> get $columns => [
    slug,
    title,
    description,
    position,
    hash,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'docs';
  @override
  i0.VerificationContext validateIntegrity(
    i0.Insertable<i1.DocRow> instance, {
    bool isInserting = false,
  }) {
    final context = i0.VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('slug')) {
      context.handle(
        _slugMeta,
        slug.isAcceptableOrUnknown(data['slug']!, _slugMeta),
      );
    } else if (isInserting) {
      context.missing(_slugMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_descriptionMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('hash')) {
      context.handle(
        _hashMeta,
        hash.isAcceptableOrUnknown(data['hash']!, _hashMeta),
      );
    } else if (isInserting) {
      context.missing(_hashMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<i0.GeneratedColumn> get $primaryKey => {slug};
  @override
  i1.DocRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return i1.DocRow(
      slug: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}slug'],
      )!,
      title: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      description: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}description'],
      )!,
      position: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      hash: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.string,
        data['${effectivePrefix}hash'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        i0.DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $DocsTable createAlias(String alias) {
    return $DocsTable(attachedDatabase, alias);
  }
}

class DocRow extends i0.DataClass implements i0.Insertable<i1.DocRow> {
  /// The file name without `.md`, which is also the page's URL:
  /// `/docs/<slug>`.
  final String slug;

  /// The page's first `#` heading.
  final String title;

  /// The page's first paragraph, what a hit shows when the match is not in
  /// the body.
  final String description;

  /// Where the page sits in the sidebar.
  final int position;

  /// The manifest's hash of the page's source: a different one means the
  /// page changed and has to be indexed again.
  final String hash;

  /// When this device stored this version of the page.
  final DateTime updatedAt;
  const DocRow({
    required this.slug,
    required this.title,
    required this.description,
    required this.position,
    required this.hash,
    required this.updatedAt,
  });
  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    map['slug'] = i0.Variable<String>(slug);
    map['title'] = i0.Variable<String>(title);
    map['description'] = i0.Variable<String>(description);
    map['position'] = i0.Variable<int>(position);
    map['hash'] = i0.Variable<String>(hash);
    map['updated_at'] = i0.Variable<DateTime>(updatedAt);
    return map;
  }

  i1.DocsCompanion toCompanion(bool nullToAbsent) {
    return i1.DocsCompanion(
      slug: i0.Value(slug),
      title: i0.Value(title),
      description: i0.Value(description),
      position: i0.Value(position),
      hash: i0.Value(hash),
      updatedAt: i0.Value(updatedAt),
    );
  }

  factory DocRow.fromJson(
    Map<String, dynamic> json, {
    i0.ValueSerializer? serializer,
  }) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return DocRow(
      slug: serializer.fromJson<String>(json['slug']),
      title: serializer.fromJson<String>(json['title']),
      description: serializer.fromJson<String>(json['description']),
      position: serializer.fromJson<int>(json['position']),
      hash: serializer.fromJson<String>(json['hash']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({i0.ValueSerializer? serializer}) {
    serializer ??= i0.driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'slug': serializer.toJson<String>(slug),
      'title': serializer.toJson<String>(title),
      'description': serializer.toJson<String>(description),
      'position': serializer.toJson<int>(position),
      'hash': serializer.toJson<String>(hash),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  i1.DocRow copyWith({
    String? slug,
    String? title,
    String? description,
    int? position,
    String? hash,
    DateTime? updatedAt,
  }) => i1.DocRow(
    slug: slug ?? this.slug,
    title: title ?? this.title,
    description: description ?? this.description,
    position: position ?? this.position,
    hash: hash ?? this.hash,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  DocRow copyWithCompanion(i1.DocsCompanion data) {
    return DocRow(
      slug: data.slug.present ? data.slug.value : this.slug,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present
          ? data.description.value
          : this.description,
      position: data.position.present ? data.position.value : this.position,
      hash: data.hash.present ? data.hash.value : this.hash,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocRow(')
          ..write('slug: $slug, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('position: $position, ')
          ..write('hash: $hash, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(slug, title, description, position, hash, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is i1.DocRow &&
          other.slug == this.slug &&
          other.title == this.title &&
          other.description == this.description &&
          other.position == this.position &&
          other.hash == this.hash &&
          other.updatedAt == this.updatedAt);
}

class DocsCompanion extends i0.UpdateCompanion<i1.DocRow> {
  final i0.Value<String> slug;
  final i0.Value<String> title;
  final i0.Value<String> description;
  final i0.Value<int> position;
  final i0.Value<String> hash;
  final i0.Value<DateTime> updatedAt;
  final i0.Value<int> rowid;
  const DocsCompanion({
    this.slug = const i0.Value.absent(),
    this.title = const i0.Value.absent(),
    this.description = const i0.Value.absent(),
    this.position = const i0.Value.absent(),
    this.hash = const i0.Value.absent(),
    this.updatedAt = const i0.Value.absent(),
    this.rowid = const i0.Value.absent(),
  });
  DocsCompanion.insert({
    required String slug,
    required String title,
    required String description,
    required int position,
    required String hash,
    required DateTime updatedAt,
    this.rowid = const i0.Value.absent(),
  }) : slug = i0.Value(slug),
       title = i0.Value(title),
       description = i0.Value(description),
       position = i0.Value(position),
       hash = i0.Value(hash),
       updatedAt = i0.Value(updatedAt);
  static i0.Insertable<i1.DocRow> custom({
    i0.Expression<String>? slug,
    i0.Expression<String>? title,
    i0.Expression<String>? description,
    i0.Expression<int>? position,
    i0.Expression<String>? hash,
    i0.Expression<DateTime>? updatedAt,
    i0.Expression<int>? rowid,
  }) {
    return i0.RawValuesInsertable({
      if (slug != null) 'slug': slug,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (position != null) 'position': position,
      if (hash != null) 'hash': hash,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  i1.DocsCompanion copyWith({
    i0.Value<String>? slug,
    i0.Value<String>? title,
    i0.Value<String>? description,
    i0.Value<int>? position,
    i0.Value<String>? hash,
    i0.Value<DateTime>? updatedAt,
    i0.Value<int>? rowid,
  }) {
    return i1.DocsCompanion(
      slug: slug ?? this.slug,
      title: title ?? this.title,
      description: description ?? this.description,
      position: position ?? this.position,
      hash: hash ?? this.hash,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, i0.Expression> toColumns(bool nullToAbsent) {
    final map = <String, i0.Expression>{};
    if (slug.present) {
      map['slug'] = i0.Variable<String>(slug.value);
    }
    if (title.present) {
      map['title'] = i0.Variable<String>(title.value);
    }
    if (description.present) {
      map['description'] = i0.Variable<String>(description.value);
    }
    if (position.present) {
      map['position'] = i0.Variable<int>(position.value);
    }
    if (hash.present) {
      map['hash'] = i0.Variable<String>(hash.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = i0.Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = i0.Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocsCompanion(')
          ..write('slug: $slug, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('position: $position, ')
          ..write('hash: $hash, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}
