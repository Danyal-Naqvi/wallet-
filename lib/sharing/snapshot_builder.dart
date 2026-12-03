import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../models/expense.dart';
import '../services/database_helper.dart';

class SnapshotData {
  final Uint8List rawJsonBytes;
  final Uint8List gzippedBytes;
  final String sha256;
  final int recordCount;

  const SnapshotData({
    required this.rawJsonBytes,
    required this.gzippedBytes,
    required this.sha256,
    required this.recordCount,
  });

  int get rawSizeBytes => rawJsonBytes.length;
  int get gzippedSizeBytes => gzippedBytes.length;
}

class SnapshotBuilder {
  final Future<List<Expense>> Function() _readAllExpenses;

  SnapshotBuilder({
    DatabaseHelper? databaseHelper,
    Future<List<Expense>> Function()? readAllExpenses,
  }) : _readAllExpenses =
            readAllExpenses ??
                (databaseHelper ?? DatabaseHelper.instance)
                    .getAllExpensesIncludingDeleted;

  Future<SnapshotData> build() async {
    final records = await _readAllExpenses();
    return buildFromRecords(records);
  }

  static Future<SnapshotData> buildFromRecords(List<Expense> records) async {
    final serializedRecords = records.map((expense) => expense.toJson()).toList();
    final result = await Isolate.run(
      () => _buildSnapshot(serializedRecords),
    );
    return SnapshotData(
      rawJsonBytes: Uint8List.fromList(result['rawJsonBytes'] as List<int>),
      gzippedBytes: Uint8List.fromList(result['gzippedBytes'] as List<int>),
      sha256: result['sha256'] as String,
      recordCount: result['recordCount'] as int,
    );
  }
}

Map<String, Object> _buildSnapshot(List<Map<String, dynamic>> records) {
  final rawJsonBytes = utf8.encode(jsonEncode({
    'schemaVersion': 1,
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'records': records,
  }));
  final gzippedBytes = gzip.encode(rawJsonBytes);
  return {
    'rawJsonBytes': rawJsonBytes,
    'gzippedBytes': gzippedBytes,
    'sha256': sha256.convert(gzippedBytes).toString(),
    'recordCount': records.length,
  };
}
