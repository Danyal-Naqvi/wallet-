import 'dart:convert';
import 'dart:typed_data';

import 'package:googleapis/drive/v3.dart' as drive;
import 'package:share_plus/share_plus.dart';

import '../config/drive_config.dart';
import 'drive_file_store.dart';
import 'manifest_builder.dart';
import 'sharing_state.dart';
import 'sharing_transport.dart';
import 'snapshot_builder.dart';

class DriveTransport implements SharingTransport {
  final SnapshotBuilder _snapshotBuilder;
  final DriveFileStore _fileStore;
  final SharingStateStore _stateStore;
  final Future<void> Function(PublisherState state)? _onFirstPublish;

  DriveTransport({
    SnapshotBuilder? snapshotBuilder,
    DriveFileStore? fileStore,
    SharingStateStore? stateStore,
    Future<void> Function(PublisherState state)? onFirstPublish,
  })  : _snapshotBuilder = snapshotBuilder ?? SnapshotBuilder(),
        _fileStore = fileStore ?? GoogleDriveFileStore(),
        _stateStore = stateStore ?? SharingStateStore(),
        _onFirstPublish = onFirstPublish;

  Future<PublisherState> loadState() => _stateStore.load();

  String? buildShareLink(PublisherState state) {
    final manifestFileId = state.manifestFileId;
    if (manifestFileId == null) return null;
    return 'https://$kShareLinkHost/open?c=$manifestFileId';
  }

  Future<void> shareLink(PublisherState state) async {
    final link = buildShareLink(state);
    if (link == null) throw StateError('Publish data before sharing a link.');
    await Share.share("I'm sharing my expense data with you in the app. "
        'Tap to open: $link');
  }

  @override
  Future<PublishResult> publishSnapshot({required int datasetVersion}) async {
    return _publish(datasetVersion: datasetVersion, retryToken: true);
  }

  Future<PublishResult> _publish({
    required int datasetVersion,
    required bool retryToken,
  }) async {
    final previous = await _stateStore.load();
    final wasFirstPublish = previous.manifestFileId == null;
    try {
      final snapshot = await _snapshotBuilder.build();
      final folderId = await _fileStore.findOrCreateFolder(
        knownFolderId: previous.folderId,
      );
      final knownSnapshotFileId = previous.snapshotFileId ??
          await _fileStore.findFileId(
            folderId: folderId,
            name: 'snapshot.json.gz',
          );
      final snapshotUpload = await _uploadOrRecreate(
        folderId: folderId,
        name: 'snapshot.json.gz',
        bytes: snapshot.gzippedBytes,
        mimeType: 'application/gzip',
        existingFileId: knownSnapshotFileId,
      );
      if (wasFirstPublish || snapshotUpload.created) {
        await _fileStore.makePublicReader(snapshotUpload.id);
      }

      final manifest = ManifestBuilder.build(
        datasetVersion: datasetVersion,
        snapshot: snapshot,
        snapshotFileId: snapshotUpload.id,
      );
      final knownManifestFileId = previous.manifestFileId ??
          await _fileStore.findFileId(
            folderId: folderId,
            name: 'manifest.json',
          );
      final manifestUpload = await _uploadOrRecreate(
        folderId: folderId,
        name: 'manifest.json',
        bytes: Uint8List.fromList(utf8.encode(jsonEncode(manifest))),
        mimeType: 'application/json',
        existingFileId: knownManifestFileId,
      );
      if (wasFirstPublish || manifestUpload.created) {
        await _fileStore.makePublicReader(manifestUpload.id);
      }

      await _stateStore.savePublished(
        folderId: folderId,
        snapshotFileId: snapshotUpload.id,
        manifestFileId: manifestUpload.id,
        datasetVersion: datasetVersion,
        snapshotHash: snapshot.sha256,
      );
      final state = await _stateStore.load();
      final result = PublishResult(
        state: state,
        shareLink: buildShareLink(state)!,
        recreatedStoredFile: snapshotUpload.recreated || manifestUpload.recreated,
      );
      if (wasFirstPublish) {
        if (_onFirstPublish != null) {
          await _onFirstPublish(state);
        } else {
          await shareLink(state);
        }
      }
      return result;
    } on drive.DetailedApiRequestError catch (error) {
      if (retryToken && error.status == 401) {
        return _publish(datasetVersion: datasetVersion, retryToken: false);
      }
      rethrow;
    }
  }

  Future<_UploadOutcome> _uploadOrRecreate({
    required String folderId,
    required String name,
    required Uint8List bytes,
    required String mimeType,
    required String? existingFileId,
  }) async {
    try {
      final file = await _fileStore.uploadFile(
        folderId: folderId,
        name: name,
        bytes: bytes,
        mimeType: mimeType,
        fileId: existingFileId,
      );
      return _UploadOutcome(file.id, created: file.created, recreated: false);
    } on drive.DetailedApiRequestError catch (error) {
      if (existingFileId == null || error.status != 404) rethrow;
      final recreated = await _fileStore.uploadFile(
        folderId: folderId,
        name: name,
        bytes: bytes,
        mimeType: mimeType,
      );
      return _UploadOutcome(recreated.id, created: true, recreated: true);
    }
  }

  @override
  Future<void> stopSharing() async {
    final state = await _stateStore.load();
    await _fileStore.deleteFile(state.snapshotFileId);
    await _fileStore.deleteFile(state.manifestFileId);
    await _stateStore.clearPublishedState();
  }
}

class _UploadOutcome {
  final String id;
  final bool created;
  final bool recreated;

  const _UploadOutcome(this.id, {required this.created, required this.recreated});
}
