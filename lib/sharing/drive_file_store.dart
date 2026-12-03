import 'dart:async';
import 'dart:typed_data';

import 'package:googleapis/drive/v3.dart' as drive;

import 'google_drive_auth.dart';

const String kExpenseShareFolderName = 'ExpenseShare';
const int _resumableUploadThresholdBytes = 5 * 1024 * 1024;

class StoredDriveFile {
  final String id;
  final bool created;

  const StoredDriveFile(this.id, {required this.created});
}

abstract class DriveFileStore {
  Future<String> findOrCreateFolder({String? knownFolderId});
  Future<String?> findFileId({required String folderId, required String name});
  Future<StoredDriveFile> uploadFile({
    required String folderId,
    required String name,
    required Uint8List bytes,
    required String mimeType,
    String? fileId,
  });
  Future<void> makePublicReader(String fileId);
  Future<void> deleteFile(String? fileId);
}

class GoogleDriveFileStore implements DriveFileStore {
  final GoogleDriveAuth _auth;

  GoogleDriveFileStore({GoogleDriveAuth? auth}) : _auth = auth ?? GoogleDriveAuth();

  Future<T> _withApi<T>(Future<T> Function(drive.DriveApi api) action) async {
    final session = await _auth.authenticate();
    try {
      return await action(session.api);
    } finally {
      session.close();
    }
  }

  @override
  Future<String> findOrCreateFolder({String? knownFolderId}) async {
    return _withApi((api) async {
      if (knownFolderId != null) {
        try {
          final folder = await api.files.get(knownFolderId, $fields: 'id');
          if (folder is drive.File && folder.id != null) return folder.id!;
        } on drive.DetailedApiRequestError catch (error) {
          if (error.status != 404) rethrow;
        }
      }
      final result = await api.files.list(
        q: "name = '$kExpenseShareFolderName' and "
            "mimeType = 'application/vnd.google-apps.folder' and trashed = false",
        spaces: 'drive',
        pageSize: 1,
        $fields: 'files(id,name)',
      );
      if (result.files?.isNotEmpty == true) return result.files!.first.id!;
      final folder = await api.files.create(
        drive.File(
          name: kExpenseShareFolderName,
          mimeType: 'application/vnd.google-apps.folder',
        ),
        $fields: 'id,name',
      );
      return folder.id!;
    });
  }

  @override
  Future<String?> findFileId({
    required String folderId,
    required String name,
  }) async {
    return _withApi((api) async {
      final result = await api.files.list(
        q: "'$folderId' in parents and name = '$name' and trashed = false",
        spaces: 'drive',
        pageSize: 1,
        $fields: 'files(id,name)',
      );
      return result.files?.isNotEmpty == true ? result.files!.first.id : null;
    });
  }

  @override
  Future<StoredDriveFile> uploadFile({
    required String folderId,
    required String name,
    required Uint8List bytes,
    required String mimeType,
    String? fileId,
  }) async {
    return _withApi((api) async {
      final media = drive.Media(Stream<List<int>>.value(bytes), bytes.length,
          contentType: mimeType);
      final resumable = bytes.length > _resumableUploadThresholdBytes;
      final options = resumable
          ? drive.UploadOptions.resumable
          : drive.UploadOptions.defaultOptions;
      if (fileId != null) {
        final updated = await api.files.update(
          drive.File(name: name, mimeType: mimeType),
          fileId,
          uploadMedia: media,
          uploadOptions: options,
          $fields: 'id,name',
        );
        return StoredDriveFile(updated.id!, created: false);
      }
      final created = await api.files.create(
        drive.File(
          name: name,
          parents: <String>[folderId],
          mimeType: mimeType,
        ),
        uploadMedia: media,
        uploadOptions: options,
        $fields: 'id,name',
      );
      return StoredDriveFile(created.id!, created: true);
    });
  }

  @override
  Future<void> makePublicReader(String fileId) async {
    await _withApi((api) async {
      final permissions = await api.permissions.list(
        fileId,
        $fields: 'permissions(type,role)',
      );
      final hasPublicReader = permissions.permissions?.any(
            (permission) =>
                permission.type == 'anyone' && permission.role == 'reader',
          ) ??
          false;
      if (!hasPublicReader) {
        await api.permissions.create(
          drive.Permission(type: 'anyone', role: 'reader'),
          fileId,
          $fields: 'id,type,role',
        );
      }
    });
  }

  @override
  Future<void> deleteFile(String? fileId) async {
    if (fileId == null) return;
    await _withApi((api) async {
      try {
        await api.files.delete(fileId);
      } on drive.DetailedApiRequestError catch (error) {
        if (error.status != 404) rethrow;
      }
    });
  }
}
