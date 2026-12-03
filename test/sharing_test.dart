import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wallet/models/expense.dart';
import 'package:wallet/services/database_helper.dart';
import 'package:wallet/sharing/snapshot_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('expense sharing storage', () {
    test('migration is safe to run twice', () async {
      final database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      addTearDown(database.close);
      await database.execute('''
        CREATE TABLE expenses (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          amount REAL NOT NULL,
          date TEXT NOT NULL,
          tag TEXT NOT NULL
        )
      ''');
      await database.insert('expenses', {
        'name': 'Lunch',
        'amount': 12.5,
        'date': '2026-01-01T12:00:00.000',
        'tag': 'Food',
      });

      await DatabaseHelper.migrateExpenses(database);
      await DatabaseHelper.migrateExpenses(database);

      final rows = await database.query('expenses');
      expect(rows, hasLength(1));
      expect(rows.single['id'], isA<String>());
      expect(rows.single['updatedAt'], isNotEmpty);
      expect(rows.single['deleted'], 0);
    });

    test('soft delete hides items from lists and totals', () async {
      final helper = DatabaseHelper.forDatabasePath(
        inMemoryDatabasePath,
        databaseFactoryFfi,
      );
      addTearDown(helper.close);
      final active = Expense(
        name: 'Active', amount: 10, date: DateTime.now(), tag: 'General',
      );
      final deleted = Expense(
        name: 'Deleted', amount: 20, date: DateTime.now(), tag: 'General',
      );
      await helper.insertExpenses([active, deleted]);
      await helper.deleteExpense(deleted.id);

      expect(await helper.getExpenses(), [isA<Expense>().having(
        (expense) => expense.id, 'id', active.id,
      )]);
      final summary = await helper.summarizeExpenses(
        startInclusive: DateTime.now().subtract(const Duration(days: 1)),
        endExclusive: DateTime.now().add(const Duration(days: 1)),
        groupBy: 'none',
      );
      expect(summary['count'], 1);
      expect(summary['total'], 10);
    });
  });

  group('snapshot builder', () {
    final records = [
      Expense(
        id: 'active-id',
        name: 'Active',
        amount: 10,
        date: DateTime.utc(2026, 1, 1),
        tag: 'General',
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
      Expense(
        id: 'deleted-id',
        name: 'Deleted',
        amount: 20,
        date: DateTime.utc(2026, 1, 2),
        tag: 'General',
        updatedAt: DateTime.utc(2026, 1, 2),
        deleted: true,
      ),
    ];

    test('includes deleted records and round-trips', () async {
      final snapshot = await SnapshotBuilder(
        readAllExpenses: () async => records,
      ).build();
      final decoded = jsonDecode(utf8.decode(gzip.decode(snapshot.gzippedBytes)))
          as Map<String, dynamic>;
      final decodedRecords = decoded['records'] as List<dynamic>;

      expect(decoded['schemaVersion'], 1);
      expect(decodedRecords, hasLength(2));
      expect(decodedRecords, records.map((expense) => expense.toJson()).toList());
      expect(decodedRecords.last['id'], 'deleted-id');
      expect(decodedRecords.last['deleted'], isTrue);
    });

    test('checksum matches gzipped bytes', () async {
      final snapshot = await SnapshotBuilder.buildFromRecords(records);
      expect(snapshot.sha256, sha256.convert(snapshot.gzippedBytes).toString());
    });
  });
}
