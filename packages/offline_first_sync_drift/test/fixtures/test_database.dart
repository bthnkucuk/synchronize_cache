import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:offline_first_sync_drift/offline_first_sync_drift.dart';

import 'test_database.drift.dart';

export 'test_database.drift.dart';

// Мок транспорта
class MockTransport implements TransportAdapter {
  final List<Map<String, dynamic>> pullResponses = [];
  final List<Op> pushedOps = [];
  bool healthStatus = true;
  int pullCallCount = 0;
  int pushCallCount = 0;
  String? lastAfterId;

  @override
  Future<PullPage> pull({
    required String kind,
    required DateTime updatedSince,
    required int pageSize,
    String? pageToken,
    String? afterId,
    bool includeDeleted = true,
  }) async {
    pullCallCount++;
    lastAfterId = afterId;
    return PullPage(items: pullResponses);
  }

  @override
  Future<BatchPushResult> push(List<Op> ops) async {
    pushCallCount++;
    pushedOps.addAll(ops);
    return BatchPushResult(
      results: ops
          .map((op) => OpPushResult(opId: op.opId, result: const PushSuccess()))
          .toList(),
    );
  }

  @override
  Future<PushResult> forcePush(Op op) async {
    pushedOps.add(op);
    return const PushSuccess();
  }

  @override
  Future<FetchResult> fetch({required String kind, required String id}) async =>
      const FetchNotFound();

  @override
  Future<bool> health() async => healthStatus;
}

// Тестовая модель
class TestItem {
  TestItem({
    required this.id,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.name,
  });

  final String id;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final String name;

  factory TestItem.fromJson(Map<String, dynamic> json) => TestItem(
    id: json['id'] as String,
    updatedAt: DateTime.parse(json['updated_at'] as String),
    deletedAt: json['deleted_at'] != null
        ? DateTime.parse(json['deleted_at'] as String)
        : null,
    name: json['name'] as String,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'updated_at': updatedAt.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
    'name': name,
  };
}

// Тестовая таблица
@UseRowClass(TestItem, generateInsertable: true)
class TestItems extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get name => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// A row scoped to its owner, the way an app that keeps several accounts in
/// one database declares its tables: the key is `(user_id, id)` and the
/// entity id the outbox carries is the `id` part of it.
class ScopedItem {
  ScopedItem({
    required this.userId,
    required this.id,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.name,
  });

  final String userId;
  final String id;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final String name;

  factory ScopedItem.fromJson(Map<String, dynamic> json) => ScopedItem(
    userId: json['user_id'] as String,
    id: json['id'] as String,
    updatedAt: DateTime.parse(json['updated_at'] as String),
    deletedAt: json['deleted_at'] != null
        ? DateTime.parse(json['deleted_at'] as String)
        : null,
    name: json['name'] as String,
  );

  Map<String, dynamic> toJson() => {
    'user_id': userId,
    'id': id,
    'updated_at': updatedAt.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
    'name': name,
  };
}

@UseRowClass(ScopedItem, generateInsertable: true)
class ScopedItems extends Table with SyncColumns {
  TextColumn get userId => text()();
  TextColumn get id => text()();
  TextColumn get name => text()();

  @override
  Set<Column> get primaryKey => {userId, id};
}

/// A row keyed on two columns, neither of them called `id`: nothing here can
/// be matched against the entity id an outbox operation carries.
class SlugItem {
  SlugItem({
    required this.userId,
    required this.slug,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.name,
  });

  final String userId;
  final String slug;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final String name;

  factory SlugItem.fromJson(Map<String, dynamic> json) => SlugItem(
    userId: json['user_id'] as String,
    slug: json['slug'] as String,
    updatedAt: DateTime.parse(json['updated_at'] as String),
    deletedAt: json['deleted_at'] != null
        ? DateTime.parse(json['deleted_at'] as String)
        : null,
    name: json['name'] as String,
  );

  Map<String, dynamic> toJson() => {
    'user_id': userId,
    'slug': slug,
    'updated_at': updatedAt.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
    'name': name,
  };
}

@UseRowClass(SlugItem, generateInsertable: true)
class SlugItems extends Table with SyncColumns {
  TextColumn get userId => text()();
  TextColumn get slug => text()();
  TextColumn get name => text()();

  @override
  Set<Column> get primaryKey => {userId, slug};
}

/// A row with two fields of its own, for what a queued edit of one field
/// carries after an edit of the other was resolved against another client.
class Card {
  Card({
    required this.id,
    required this.updatedAt,
    this.deletedAt,
    this.deletedAtLocal,
    required this.title,
    required this.body,
  });

  final String id;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final DateTime? deletedAtLocal;
  final String title;
  final String body;

  factory Card.fromJson(Map<String, dynamic> json) => Card(
    id: json['id'] as String,
    updatedAt: DateTime.parse(json['updated_at'] as String),
    deletedAt: json['deleted_at'] != null
        ? DateTime.parse(json['deleted_at'] as String)
        : null,
    title: json['title'] as String,
    body: json['body'] as String,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'updated_at': updatedAt.toIso8601String(),
    'deleted_at': deletedAt?.toIso8601String(),
    'title': title,
    'body': body,
  };
}

@UseRowClass(Card, generateInsertable: true)
class Cards extends Table with SyncColumns {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get body => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DriftDatabase(
  include: {'package:offline_first_sync_drift/src/sync_tables.drift'},
  tables: [TestItems, ScopedItems, SlugItems, Cards],
)
class TestDatabase extends $TestDatabase with SyncDatabaseMixin {
  TestDatabase([QueryExecutor? executor])
    : super(executor ?? NativeDatabase.memory());

  @override
  int get schemaVersion => 1;
}
