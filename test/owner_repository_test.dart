import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:wallet/services/database_helper.dart';
import 'package:wallet/sharing/owner_models.dart';
import 'package:wallet/sharing/owner_poller.dart';
import 'package:wallet/sharing/owner_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final records = [
    {
      'id': 'active',
      'name': 'Shared coffee',
      'amount': 4.5,
      'date': '2026-01-01T00:00:00.000Z',
      'tag': 'General',
      'updatedAt': '2026-01-01T00:00:00.000Z',
      'deleted': false,
    },
    {
      'id': 'deleted',
      'name': 'Deleted item',
      'amount': 8,
      'date': '2026-01-02T00:00:00.000Z',
      'tag': 'General',
      'updatedAt': '2026-01-02T00:00:00.000Z',
      'deleted': true,
    },
  ];

  List<int> snapshotBytes(List<Map<String, dynamic>> values) => gzip.encode(
        utf8.encode(jsonEncode({
          'schemaVersion': 1,
          'generatedAt': '2026-01-01T00:00:00.000Z',
          'records': values,
        })),
      );

  Map<String, dynamic> manifest(List<int> bytes, {int version = 1}) => {
        'schemaVersion': 1,
        'datasetVersion': version,
        'publishedAt': '2026-01-01T00:00:00.000Z',
        'snapshotFileId': 'snapshot-id',
        'snapshotSha256': sha256.convert(bytes).toString(),
        'sizeBytes': bytes.length,
        'recordCount': 2,
      };

  Future<DatabaseHelper> helper() async {
    final value = DatabaseHelper.forDatabasePath(
      inMemoryDatabasePath,
      databaseFactoryFfi,
    );
    addTearDown(value.close);
    await value.database;
    return value;
  }

  test('imports valid data and excludes deleted records', () async {
    final db = await helper();
    final bytes = snapshotBytes(records);
    final client = MockClient((request) async {
      if (request.url.path.endsWith('manifest-id')) {
        return http.Response(jsonEncode(manifest(bytes)), 200, headers: {'etag': 'v1'});
      }
      return http.Response.bytes(bytes, 200);
    });
    final repository = OwnerRepository(databaseHelper: db, httpClient: client);

    final result = await repository.importFromManifestId('manifest-id');

    expect(result.changed, isTrue);
    expect(result.subscription.datasetVersion, 1);
    expect(await repository.expenses('manifest-id'), hasLength(1));
  });

  test('unchanged version does not download the snapshot again', () async {
    final db = await helper();
    final bytes = snapshotBytes(records);
    var snapshotRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('manifest-id')) {
        return http.Response(jsonEncode(manifest(bytes)), 200);
      }
      snapshotRequests++;
      return http.Response.bytes(bytes, 200);
    });
    final repository = OwnerRepository(databaseHelper: db, httpClient: client);
    await repository.importFromManifestId('manifest-id');
    final result = await repository.importFromManifestId('manifest-id');

    expect(result.changed, isFalse);
    expect(snapshotRequests, 1);
  });

  test('checksum mismatch retries once then keeps old data', () async {
    final db = await helper();
    final goodBytes = snapshotBytes(records);
    var mode = 'good';
    var snapshotRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('manifest-id')) {
        return http.Response(jsonEncode(manifest(goodBytes, version: mode == 'good' ? 1 : 2)), 200);
      }
      snapshotRequests++;
      return http.Response.bytes(mode == 'good' ? goodBytes : [1, 2, 3], 200);
    });
    final repository = OwnerRepository(databaseHelper: db, httpClient: client);
    await repository.importFromManifestId('manifest-id');
    mode = 'bad';

    await expectLater(
      repository.importFromManifestId('manifest-id'),
      throwsA(isA<OwnerImportException>()),
    );
    expect(snapshotRequests, 3);
    expect(await repository.expenses('manifest-id'), hasLength(1));
  });

  test('404 marks sharing as ended and keeps local data', () async {
    final db = await helper();
    final bytes = snapshotBytes(records);
    var ended = false;
    final client = MockClient((request) async {
      if (ended) return http.Response('', 404);
      if (request.url.path.endsWith('manifest-id')) {
        return http.Response(jsonEncode(manifest(bytes)), 200);
      }
      return http.Response.bytes(bytes, 200);
    });
    final repository = OwnerRepository(databaseHelper: db, httpClient: client);
    await repository.importFromManifestId('manifest-id');
    ended = true;
    final result = await repository.importFromManifestId('manifest-id');

    expect(result.subscription.isSharingEnded, isTrue);
    expect(await repository.expenses('manifest-id'), hasLength(1));
  });

  test('304 and no-ETag version fallback do not reimport data', () async {
    final db = await helper();
    final bytes = snapshotBytes(records);
    var mode = 0;
    var snapshotRequests = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('manifest-id')) {
        if (mode == 1) return http.Response('', 304);
        return http.Response(jsonEncode(manifest(bytes)), 200, headers: mode == 0 ? {'etag': 'v1'} : {});
      }
      snapshotRequests++;
      return http.Response.bytes(bytes, 200);
    });
    final repository = OwnerRepository(databaseHelper: db, httpClient: client);
    final first = await repository.importFromManifestId('manifest-id');
    mode = 1;
    await repository.importFromManifestId('manifest-id', ifNoneMatch: first.subscription.lastEtag);
    mode = 2;
    final fallback = await repository.importFromManifestId('manifest-id');

    expect(fallback.changed, isFalse);
    expect(snapshotRequests, 1);
  });

  test('atomic replacement leaves the previous copy when replacement fails', () async {
    final db = await helper();
    final goodBytes = snapshotBytes(records);
    final duplicateBytes = snapshotBytes([records.first, records.first]);
    var secondVersion = false;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('manifest-id')) {
        final bytes = secondVersion ? duplicateBytes : goodBytes;
        return http.Response(jsonEncode(manifest(bytes, version: secondVersion ? 2 : 1)), 200);
      }
      return http.Response.bytes(secondVersion ? duplicateBytes : goodBytes, 200);
    });
    final repository = OwnerRepository(databaseHelper: db, httpClient: client);
    await repository.importFromManifestId('manifest-id');
    secondVersion = true;

    await expectLater(repository.importFromManifestId('manifest-id'), throwsA(anything));
    expect(await repository.expenses('manifest-id'), hasLength(1));
  });

  test('backoff doubles to a maximum and jitter stays within 20 percent', () {
    expect(OwnerPoller.backoffDelay(0), kPollInterval);
    expect(OwnerPoller.backoffDelay(1), const Duration(minutes: 10));
    expect(OwnerPoller.backoffDelay(10), const Duration(minutes: 30));
    final delay = OwnerPoller(random: Random(1)).nextDelay(0);
    expect(delay.inMilliseconds, greaterThanOrEqualTo(kPollInterval.inMilliseconds * 0.8));
    expect(delay.inMilliseconds, lessThanOrEqualTo(kPollInterval.inMilliseconds * 1.2));
  });
}
