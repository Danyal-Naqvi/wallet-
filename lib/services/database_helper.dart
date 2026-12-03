import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/expense.dart';
import '../providers/settings_provider.dart';
import '../sharing/owner_models.dart';
import '../sharing/sharing_state.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static final Uuid _uuid = Uuid();

  Database? _database;
  final DatabaseFactory? _databaseFactory;
  final String _filePath;

  DatabaseHelper._init()
      : _databaseFactory = null,
        _filePath = 'wallet.db';

  DatabaseHelper.forDatabasePath(this._filePath, this._databaseFactory);

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB(_filePath);
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    if (_databaseFactory != null) {
      return _databaseFactory.openDatabase(
        filePath,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: _createDB,
          onUpgrade: _onUpgrade,
        ),
      );
    }
    final dbPath = await getDatabasesPath();
    return openDatabase(
      join(dbPath, filePath),
      version: 3,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await _createExpensesTable(db);
    await _createOwnerSharingTables(db);
    await db.execute('''
      CREATE TABLE tags (
        name TEXT PRIMARY KEY,
        allowanceLimit REAL,
        duration INTEGER,
        allowanceStart TEXT
      )
    ''');
    await db.insert('tags', {
      'name': 'General',
      'allowanceLimit': null,
      'duration': 30,
      'allowanceStart': null,
    });
  }

  static Future<void> _createExpensesTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE expenses (
        localId INTEGER PRIMARY KEY AUTOINCREMENT,
        id TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        tag TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        deleted INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static Future<void> _createOwnerSharingTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE owner_subscriptions (
        manifestFileId TEXT PRIMARY KEY,
        datasetVersion INTEGER NOT NULL DEFAULT 0,
        lastEtag TEXT,
        lastCheckedAt TEXT,
        publishedAt TEXT,
        status TEXT NOT NULL,
        lastError TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE owner_expenses (
        manifestFileId TEXT NOT NULL,
        id TEXT NOT NULL,
        name TEXT NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        tag TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        PRIMARY KEY (manifestFileId, id)
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) await migrateExpenses(db);
    if (oldVersion < 3) await _createOwnerSharingTables(db);
  }

  static Future<void> migrateExpenses(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(expenses)');
    final idColumn = columns.firstWhere((column) => column['name'] == 'id');
    final idType = (idColumn['type'] as String).toUpperCase();

    if (idType.contains('INTEGER')) {
      await db.transaction((transaction) async {
        final rows = await transaction.query('expenses');
        await transaction.execute('ALTER TABLE expenses RENAME TO expenses_legacy');
        await _createExpensesTable(transaction);
        final now = DateTime.now().toUtc().toIso8601String();
        for (final row in rows) {
          await transaction.insert('expenses', {
            'id': _uuid.v4(),
            'name': row['name'],
            'amount': row['amount'],
            'date': row['date'],
            'tag': row['tag'] ?? 'General',
            'updatedAt': now,
            'deleted': 0,
          });
        }
        await transaction.execute('DROP TABLE expenses_legacy');
      });
      return;
    }

    final names = columns.map((column) => column['name'] as String).toSet();
    if (!names.contains('updatedAt')) {
      await db.execute('ALTER TABLE expenses ADD COLUMN updatedAt TEXT');
    }
    if (!names.contains('deleted')) {
      await db.execute(
        'ALTER TABLE expenses ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0',
      );
    }
    await db.rawUpdate(
      "UPDATE expenses SET updatedAt = ? WHERE updatedAt IS NULL OR updatedAt = ''",
      [DateTime.now().toUtc().toIso8601String()],
    );
  }

  Future<int> insertExpense(Expense expense) async {
    final db = await database;
    final result = await db.insert('expenses', expense.toMap());
    await SharingStateStore().markUnpublishedChanges();
    return result;
  }

  Future<void> insertExpenses(List<Expense> expenses) async {
    final db = await database;
    final batch = db.batch();
    for (final expense in expenses) {
      batch.insert('expenses', expense.toMap());
    }
    await batch.commit(noResult: true);
    await SharingStateStore().markUnpublishedChanges();
  }

  Future<int> removeGeneratedTestExpenses() async {
    final db = await database;
    return db.delete(
      'expenses',
      where: 'name LIKE ?',
      whereArgs: ['Test expense %'],
    );
  }

  Future<int> updateExpense(Expense expense) async {
    final db = await database;
    final result = await db.update(
      'expenses',
      expense.copyWith(updatedAt: DateTime.now().toUtc()).toMap(),
      where: 'id = ?',
      whereArgs: [expense.id],
    );
    await SharingStateStore().markUnpublishedChanges();
    return result;
  }

  Future<List<Map<String, dynamic>>> queryAllExpenses({
    bool includeDeleted = false,
  }) async {
    final db = await database;
    return db.query(
      'expenses',
      where: includeDeleted ? null : 'deleted = ?',
      whereArgs: includeDeleted ? null : [0],
      orderBy: 'date DESC',
    );
  }

  Future<List<Map<String, dynamic>>> queryMonthExpenses(DateTime date) async {
    final db = await database;
    final startOfMonth = DateTime(date.year, date.month, 1);
    final endOfMonth = DateTime(date.year, date.month + 1, 0, 23, 59, 59);
    return db.query(
      'expenses',
      where: 'deleted = ? AND date BETWEEN ? AND ?',
      whereArgs: [0, startOfMonth.toIso8601String(), endOfMonth.toIso8601String()],
      orderBy: 'date DESC',
    );
  }

  Future<List<Expense>> getExpenses() async {
    final result = await queryAllExpenses();
    return result.map(Expense.fromMap).toList();
  }

  Future<List<Expense>> getAllExpensesIncludingDeleted() async {
    final db = await database;
    return db.transaction((transaction) async {
      final result = await transaction.query('expenses', orderBy: 'date DESC');
      return result.map(Expense.fromMap).toList();
    });
  }

  Future<List<Expense>> getMonthExpenses(DateTime date) async {
    final result = await queryMonthExpenses(date);
    return result.map(Expense.fromMap).toList();
  }

  Future<List<Expense>> getExpensesByDateRange(
    DateTime start,
    DateTime end,
  ) async {
    final db = await database;
    final result = await db.query(
      'expenses',
      where: 'deleted = ? AND date BETWEEN ? AND ?',
      whereArgs: [0, start.toIso8601String(), end.toIso8601String()],
      orderBy: 'date DESC',
    );
    return result.map(Expense.fromMap).toList();
  }

  Future<Map<String, Object?>> summarizeExpenses({
    required DateTime startInclusive,
    required DateTime endExclusive,
    String? tag,
    String? keyword,
    required String groupBy,
  }) async {
    final db = await database;
    final conditions = <String>['deleted = ?', 'date >= ?', 'date < ?'];
    final arguments = <Object?>[
      0,
      startInclusive.toIso8601String(),
      endExclusive.toIso8601String(),
    ];
    if (tag != null && tag.trim().isNotEmpty) {
      conditions.add('tag = ? COLLATE NOCASE');
      arguments.add(tag.trim());
    }
    if (keyword != null && keyword.trim().isNotEmpty) {
      conditions.add('instr(lower(name), lower(?)) > 0');
      arguments.add(keyword.trim());
    }
    final whereClause = conditions.join(' AND ');
    final totals = (await db.rawQuery(
      '''
      SELECT COUNT(*) AS count, COALESCE(SUM(amount), 0) AS total,
             COALESCE(AVG(amount), 0) AS average
      FROM expenses WHERE $whereClause
      ''',
      arguments,
    ))
        .single;
    final groupExpression = switch (groupBy) {
      'tag' => 'tag',
      'day' => 'substr(date, 1, 10)',
      'month' => 'substr(date, 1, 7)',
      'none' => null,
      _ => throw ArgumentError.value(groupBy, 'groupBy'),
    };
    var groups = <Map<String, Object?>>[];
    if (groupExpression != null) {
      final rows = await db.rawQuery(
        '''
        SELECT $groupExpression AS label, COUNT(*) AS count,
               COALESCE(SUM(amount), 0) AS total
        FROM expenses WHERE $whereClause GROUP BY $groupExpression
        ORDER BY total DESC LIMIT 20
        ''',
        arguments,
      );
      groups = rows
          .map((row) => <String, Object?>{
                'label': row['label'],
                'count': row['count'],
                'total': row['total'],
              })
          .toList();
    }
    return {
      'startDate': _dateOnly(startInclusive),
      'endDateExclusive': _dateOnly(endExclusive),
      'count': totals['count'],
      'total': totals['total'],
      'average': totals['average'],
      'groups': groups,
    };
  }

  static String _dateOnly(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> deleteExpense(String id) async {
    final db = await database;
    await db.update(
      'expenses',
      {
        'deleted': 1,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    await SharingStateStore().markUnpublishedChanges();
  }

  Future<void> restoreExpense(String id) async {
    final db = await database;
    await db.update(
      'expenses',
      {
        'deleted': 0,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    await SharingStateStore().markUnpublishedChanges();
  }

  Future<List<OwnerSubscription>> getOwnerSubscriptions() async {
    final db = await database;
    final rows = await db.query('owner_subscriptions', orderBy: 'publishedAt DESC');
    return rows.map(_ownerSubscriptionFromMap).toList();
  }

  Future<OwnerSubscription?> getOwnerSubscription(String manifestFileId) async {
    final db = await database;
    final rows = await db.query(
      'owner_subscriptions',
      where: 'manifestFileId = ?',
      whereArgs: [manifestFileId],
    );
    return rows.isEmpty ? null : _ownerSubscriptionFromMap(rows.single);
  }

  Future<List<SharedExpense>> getOwnerExpenses(String manifestFileId) async {
    final db = await database;
    final rows = await db.query(
      'owner_expenses',
      where: 'manifestFileId = ?',
      whereArgs: [manifestFileId],
      orderBy: 'date DESC',
    );
    return rows
        .map(
          (row) => SharedExpense(
            id: row['id'] as String,
            name: row['name'] as String,
            amount: (row['amount'] as num).toDouble(),
            date: DateTime.parse(row['date'] as String),
            tag: row['tag'] as String,
            updatedAt: DateTime.parse(row['updatedAt'] as String).toUtc(),
          ),
        )
        .toList();
  }

  Future<void> replaceOwnerSubscription({
    required OwnerSubscription subscription,
    required List<SharedExpense> expenses,
  }) async {
    final db = await database;
    await db.transaction((transaction) async {
      await transaction.delete(
        'owner_expenses',
        where: 'manifestFileId = ?',
        whereArgs: [subscription.manifestFileId],
      );
      for (final expense in expenses) {
        await transaction.insert('owner_expenses', {
          'manifestFileId': subscription.manifestFileId,
          'id': expense.id,
          'name': expense.name,
          'amount': expense.amount,
          'date': expense.date.toIso8601String(),
          'tag': expense.tag,
          'updatedAt': expense.updatedAt.toUtc().toIso8601String(),
        });
      }
      await transaction.insert('owner_subscriptions', _ownerSubscriptionToMap(subscription),
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> saveOwnerSubscription(OwnerSubscription subscription) async {
    final db = await database;
    await db.insert(
      'owner_subscriptions',
      _ownerSubscriptionToMap(subscription),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeOwnerSubscription(String manifestFileId) async {
    final db = await database;
    await db.transaction((transaction) async {
      await transaction.delete(
        'owner_expenses',
        where: 'manifestFileId = ?',
        whereArgs: [manifestFileId],
      );
      await transaction.delete(
        'owner_subscriptions',
        where: 'manifestFileId = ?',
        whereArgs: [manifestFileId],
      );
    });
  }

  static OwnerSubscription _ownerSubscriptionFromMap(Map<String, Object?> map) {
    final lastCheckedAt = map['lastCheckedAt'] as String?;
    final publishedAt = map['publishedAt'] as String?;
    return OwnerSubscription(
      manifestFileId: map['manifestFileId'] as String,
      datasetVersion: (map['datasetVersion'] as num?)?.toInt() ?? 0,
      lastEtag: map['lastEtag'] as String?,
      lastCheckedAt: lastCheckedAt == null ? null : DateTime.tryParse(lastCheckedAt),
      publishedAt: publishedAt == null ? null : DateTime.tryParse(publishedAt),
      status: map['status'] as String,
      lastError: map['lastError'] as String?,
    );
  }

  static Map<String, Object?> _ownerSubscriptionToMap(OwnerSubscription subscription) {
    return {
      'manifestFileId': subscription.manifestFileId,
      'datasetVersion': subscription.datasetVersion,
      'lastEtag': subscription.lastEtag,
      'lastCheckedAt': subscription.lastCheckedAt?.toUtc().toIso8601String(),
      'publishedAt': subscription.publishedAt?.toUtc().toIso8601String(),
      'status': subscription.status,
      'lastError': subscription.lastError,
    };
  }

  Future<List<Map<String, dynamic>>> queryAllTags() async {
    final db = await database;
    return db.query('tags', orderBy: 'name ASC');
  }

  Future<List<Tag>> getTags() async {
    final result = await queryAllTags();
    return result.map(Tag.fromMap).toList();
  }

  Future<int> insertTag(Tag tag) async {
    final db = await database;
    return db.insert(
      'tags',
      tag.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<int> updateTag(Tag tag) async {
    final db = await database;
    return db.update('tags', tag.toMap(), where: 'name = ?', whereArgs: [tag.name]);
  }

  Future<int> deleteTag(String tagName) async {
    final db = await database;
    return db.delete('tags', where: 'name = ?', whereArgs: [tagName]);
  }

  Future<void> close() async {
    final db = await database;
    await db.close();
    _database = null;
  }
}
