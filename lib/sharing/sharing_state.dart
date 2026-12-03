import 'package:shared_preferences/shared_preferences.dart';

class PublisherState {
  final String? folderId;
  final String? snapshotFileId;
  final String? manifestFileId;
  final int datasetVersion;
  final DateTime? lastPublishedAt;
  final String? lastPublishedHash;
  final bool hasUnpublishedChanges;

  const PublisherState({
    required this.folderId,
    required this.snapshotFileId,
    required this.manifestFileId,
    required this.datasetVersion,
    required this.lastPublishedAt,
    required this.lastPublishedHash,
    required this.hasUnpublishedChanges,
  });

  bool get isPublished => manifestFileId != null;
}

class SharingStateStore {
  static const _folderIdKey = 'sharing_folder_id';
  static const _snapshotFileIdKey = 'sharing_snapshot_file_id';
  static const _manifestFileIdKey = 'sharing_manifest_file_id';
  static const _datasetVersionKey = 'sharing_dataset_version';
  static const _lastPublishedAtKey = 'sharing_last_published_at';
  static const _lastPublishedHashKey = 'sharing_last_published_hash';
  static const _unpublishedChangesKey = 'sharing_unpublished_changes';

  Future<PublisherState> load() async {
    final preferences = await SharedPreferences.getInstance();
    final lastPublishedAt = preferences.getString(_lastPublishedAtKey);
    return PublisherState(
      folderId: preferences.getString(_folderIdKey),
      snapshotFileId: preferences.getString(_snapshotFileIdKey),
      manifestFileId: preferences.getString(_manifestFileIdKey),
      datasetVersion: preferences.getInt(_datasetVersionKey) ?? 0,
      lastPublishedAt:
          lastPublishedAt == null ? null : DateTime.tryParse(lastPublishedAt),
      lastPublishedHash: preferences.getString(_lastPublishedHashKey),
      hasUnpublishedChanges:
          preferences.getBool(_unpublishedChangesKey) ?? false,
    );
  }

  Future<void> markUnpublishedChanges() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_unpublishedChangesKey, true);
  }

  Future<void> savePublished({
    required String folderId,
    required String snapshotFileId,
    required String manifestFileId,
    required int datasetVersion,
    required String snapshotHash,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_folderIdKey, folderId);
    await preferences.setString(_snapshotFileIdKey, snapshotFileId);
    await preferences.setString(_manifestFileIdKey, manifestFileId);
    await preferences.setInt(_datasetVersionKey, datasetVersion);
    await preferences.setString(_lastPublishedAtKey, DateTime.now().toUtc().toIso8601String());
    await preferences.setString(_lastPublishedHashKey, snapshotHash);
    await preferences.setBool(_unpublishedChangesKey, false);
  }

  Future<void> clearPublishedState() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_folderIdKey);
    await preferences.remove(_snapshotFileIdKey);
    await preferences.remove(_manifestFileIdKey);
    await preferences.remove(_datasetVersionKey);
    await preferences.remove(_lastPublishedAtKey);
    await preferences.remove(_lastPublishedHashKey);
    await preferences.remove(_unpublishedChangesKey);
  }
}
