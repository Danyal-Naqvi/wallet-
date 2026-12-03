import 'snapshot_builder.dart';

class ManifestBuilder {
  static Map<String, dynamic> build({
    required int datasetVersion,
    required SnapshotData snapshot,
    String? snapshotFileId,
  }) {
    return {
      'datasetVersion': datasetVersion,
      'schemaVersion': 1,
      'publishedAt': DateTime.now().toUtc().toIso8601String(),
      'snapshotFileId': snapshotFileId,
      'snapshotSha256': snapshot.sha256,
      'sizeBytes': snapshot.gzippedSizeBytes,
      'recordCount': snapshot.recordCount,
    };
  }
}
