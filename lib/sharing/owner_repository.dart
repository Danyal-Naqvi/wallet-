import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../config/drive_config.dart';
import '../services/database_helper.dart';
import 'owner_models.dart';

class OwnerRepository {
  final DatabaseHelper _databaseHelper;
  final http.Client _httpClient;

  OwnerRepository({
    DatabaseHelper? databaseHelper,
    http.Client? httpClient,
  })  : _databaseHelper = databaseHelper ?? DatabaseHelper.instance,
        _httpClient = httpClient ?? http.Client();

  Future<List<OwnerSubscription>> subscriptions() =>
      _databaseHelper.getOwnerSubscriptions();

  Future<OwnerSubscription?> subscription(String manifestFileId) =>
      _databaseHelper.getOwnerSubscription(manifestFileId);

  Future<List<SharedExpense>> expenses(String manifestFileId) =>
      _databaseHelper.getOwnerExpenses(manifestFileId);

  Future<void> remove(String manifestFileId) =>
      _databaseHelper.removeOwnerSubscription(manifestFileId);

  Future<OwnerImportResult> importFromManifestId(
    String manifestFileId, {
    String? ifNoneMatch,
  }) async {
    final id = manifestFileId.trim();
    final existing = await _databaseHelper.getOwnerSubscription(id);
    final checkedAt = DateTime.now().toUtc();
    http.Response manifestResponse;
    try {
      manifestResponse = await _httpClient.get(
        _readUri(id),
        headers: ifNoneMatch == null ? null : {'If-None-Match': ifNoneMatch},
      );
    } on http.ClientException catch (error) {
      await _saveError(
          existing, id, checkedAt, 'Network error: ${error.message}');
      throw OwnerNetworkException(
          'Network error. Showing the last imported data.');
    }

    if (manifestResponse.statusCode == 304 && existing != null) {
      final unchanged = _copySubscription(
        existing,
        lastCheckedAt: checkedAt,
        status: 'active',
        lastError: null,
      );
      await _databaseHelper.saveOwnerSubscription(unchanged);
      return OwnerImportResult(subscription: unchanged, changed: false);
    }
    if (manifestResponse.statusCode == 403 ||
        manifestResponse.statusCode == 404) {
      final ended = _endedSubscription(existing, id, checkedAt);
      await _databaseHelper.saveOwnerSubscription(ended);
      return OwnerImportResult(subscription: ended, changed: false);
    }
    if (manifestResponse.statusCode != 200) {
      await _saveError(
        existing,
        id,
        checkedAt,
        'Manifest request failed: HTTP ${manifestResponse.statusCode}',
      );
      throw OwnerNetworkException(
          'Could not check shared data (HTTP ${manifestResponse.statusCode}).');
    }

    late Map<String, dynamic> manifest;
    try {
      manifest = _jsonObject(manifestResponse.bodyBytes);
      if (manifest['schemaVersion'] != 1)
        throw const UnsupportedOwnerSchemaException();
    } on UnsupportedOwnerSchemaException catch (error) {
      await _saveError(existing, id, checkedAt, error.message);
      rethrow;
    } catch (_) {
      await _saveError(existing, id, checkedAt, 'Malformed manifest JSON.');
      throw const OwnerImportException('The shared manifest is malformed.');
    }

    final datasetVersion = manifest['datasetVersion'];
    final snapshotFileId = manifest['snapshotFileId'];
    final snapshotSha256 = manifest['snapshotSha256'];
    final publishedAt = _parseUtc(manifest['publishedAt']);
    if (datasetVersion is! int ||
        snapshotFileId is! String ||
        snapshotSha256 is! String ||
        publishedAt == null) {
      await _saveError(
          existing, id, checkedAt, 'Manifest is missing required fields.');
      throw const OwnerImportException(
          'The shared manifest is missing required fields.');
    }

    final etag = manifestResponse.headers['etag'];
    if (existing != null && datasetVersion <= existing.datasetVersion) {
      final unchanged = _copySubscription(
        existing,
        lastEtag: etag,
        lastCheckedAt: checkedAt,
        publishedAt: publishedAt,
        status: 'active',
        lastError: null,
      );
      await _databaseHelper.saveOwnerSubscription(unchanged);
      return OwnerImportResult(subscription: unchanged, changed: false);
    }

    Uint8List snapshotBytes;
    try {
      snapshotBytes =
          await _downloadVerifiedSnapshot(snapshotFileId, snapshotSha256);
    } on OwnerImportException catch (error) {
      await _saveError(existing, id, checkedAt, error.message);
      rethrow;
    }

    late List<SharedExpense> importedExpenses;
    try {
      final decoded = _jsonObject(gzip.decode(snapshotBytes));
      if (decoded['schemaVersion'] != 1)
        throw const UnsupportedOwnerSchemaException();
      final records = decoded['records'];
      if (records is! List) throw const FormatException();
      importedExpenses = records
          .whereType<Map>()
          .map((record) => Map<String, dynamic>.from(record))
          .where((record) => record['deleted'] != true)
          .map(SharedExpense.fromJson)
          .toList();
    } on UnsupportedOwnerSchemaException catch (error) {
      await _saveError(existing, id, checkedAt, error.message);
      rethrow;
    } catch (_) {
      await _saveError(existing, id, checkedAt, 'Malformed snapshot JSON.');
      throw const OwnerImportException('The shared snapshot is malformed.');
    }

    final active = OwnerSubscription(
      manifestFileId: id,
      datasetVersion: datasetVersion,
      lastEtag: etag,
      lastCheckedAt: checkedAt,
      publishedAt: publishedAt,
      status: 'active',
      lastError: null,
    );
    await _databaseHelper.replaceOwnerSubscription(
      subscription: active,
      expenses: importedExpenses,
    );
    return OwnerImportResult(subscription: active, changed: true);
  }

  Future<Uint8List> _downloadVerifiedSnapshot(
    String snapshotFileId,
    String expectedHash,
  ) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      http.Response response;
      try {
        response = await _httpClient.get(_readUri(snapshotFileId));
      } on http.ClientException catch (error) {
        throw OwnerNetworkException('Network error: ${error.message}');
      }
      if (response.statusCode == 403 || response.statusCode == 404) {
        throw const OwnerImportException(
            'The shared snapshot is no longer available.');
      }
      if (response.statusCode != 200) {
        throw OwnerNetworkException(
            'Snapshot request failed: HTTP ${response.statusCode}.');
      }
      final bytes = Uint8List.fromList(response.bodyBytes);
      if (sha256.convert(bytes).toString() == expectedHash) return bytes;
    }
    throw const OwnerImportException(
        'Snapshot checksum did not match. Please retry.');
  }

  Future<void> _saveError(
    OwnerSubscription? existing,
    String manifestFileId,
    DateTime checkedAt,
    String error,
  ) async {
    await _databaseHelper.saveOwnerSubscription(
      OwnerSubscription(
        manifestFileId: manifestFileId,
        datasetVersion: existing?.datasetVersion ?? 0,
        lastEtag: existing?.lastEtag,
        lastCheckedAt: checkedAt,
        publishedAt: existing?.publishedAt,
        status: 'error',
        lastError: error,
      ),
    );
  }

  OwnerSubscription _endedSubscription(
    OwnerSubscription? existing,
    String manifestFileId,
    DateTime checkedAt,
  ) {
    return OwnerSubscription(
      manifestFileId: manifestFileId,
      datasetVersion: existing?.datasetVersion ?? 0,
      lastEtag: existing?.lastEtag,
      lastCheckedAt: checkedAt,
      publishedAt: existing?.publishedAt,
      status: 'sharingEnded',
      lastError: null,
    );
  }

  OwnerSubscription _copySubscription(
    OwnerSubscription value, {
    String? lastEtag,
    DateTime? lastCheckedAt,
    DateTime? publishedAt,
    String? status,
    String? lastError,
  }) {
    return OwnerSubscription(
      manifestFileId: value.manifestFileId,
      datasetVersion: value.datasetVersion,
      lastEtag: lastEtag ?? value.lastEtag,
      lastCheckedAt: lastCheckedAt ?? value.lastCheckedAt,
      publishedAt: publishedAt ?? value.publishedAt,
      status: status ?? value.status,
      lastError: lastError,
    );
  }

  Uri _readUri(String fileId) => Uri.https(
        'www.googleapis.com',
        '/drive/v3/files/$fileId',
        {'alt': 'media', 'key': kDriveApiKey},
      );

  Map<String, dynamic> _jsonObject(List<int> bytes) {
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map) throw const FormatException();
    return Map<String, dynamic>.from(value);
  }

  DateTime? _parseUtc(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toUtc() : null;
}
