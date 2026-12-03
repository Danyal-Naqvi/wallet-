import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet/models/expense.dart';
import 'package:wallet/sharing/drive_file_store.dart';
import 'package:wallet/sharing/drive_transport.dart';
import 'package:wallet/sharing/sharing_state.dart';
import 'package:wallet/sharing/snapshot_builder.dart';

class FakeDriveFileStore implements DriveFileStore {
  final List<String> calls = [];
  int _nextId = 1;

  @override
  Future<void> deleteFile(String? fileId) async {
    calls.add('delete:$fileId');
  }

  @override
  Future<String?> findFileId({required String folderId, required String name}) async => null;

  @override
  Future<String> findOrCreateFolder({String? knownFolderId}) async {
    calls.add('folder');
    return knownFolderId ?? 'folder-id';
  }

  @override
  Future<void> makePublicReader(String fileId) async {
    calls.add('public:$fileId');
  }

  @override
  Future<StoredDriveFile> uploadFile({
    required String folderId,
    required String name,
    required Uint8List bytes,
    required String mimeType,
    String? fileId,
  }) async {
    calls.add('upload:$name:${fileId ?? 'new'}');
    return StoredDriveFile(fileId ?? 'file-${_nextId++}', created: fileId == null);
  }
}

void main() {
  final records = [
    Expense(
      id: 'expense-id',
      name: 'Coffee',
      amount: 4,
      date: DateTime.utc(2026, 1, 1),
      tag: 'General',
      updatedAt: DateTime.utc(2026, 1, 1),
    ),
  ];

  DriveTransport transportFor(FakeDriveFileStore store) {
    return DriveTransport(
      snapshotBuilder: SnapshotBuilder(readAllExpenses: () async => records),
      fileStore: store,
      onFirstPublish: (_) async {},
    );
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('first publish uploads snapshot before manifest and stores IDs', () async {
    final store = FakeDriveFileStore();
    final result = await transportFor(store).publishSnapshot(datasetVersion: 1);

    expect(result.state.datasetVersion, 1);
    expect(result.state.snapshotFileId, 'file-1');
    expect(result.state.manifestFileId, 'file-2');
    expect(store.calls, [
      'folder',
      'upload:snapshot.json.gz:new',
      'public:file-1',
      'upload:manifest.json:new',
      'public:file-2',
    ]);
  });

  test('later publish updates existing files without duplicates', () async {
    final store = FakeDriveFileStore();
    final transport = transportFor(store);
    await transport.publishSnapshot(datasetVersion: 1);
    store.calls.clear();

    final result = await transport.publishSnapshot(datasetVersion: 2);

    expect(result.state.datasetVersion, 2);
    expect(store.calls, [
      'folder',
      'upload:snapshot.json.gz:file-1',
      'upload:manifest.json:file-2',
    ]);
  });

  test('stop sharing clears stored IDs', () async {
    final store = FakeDriveFileStore();
    final transport = transportFor(store);
    await transport.publishSnapshot(datasetVersion: 1);
    await transport.stopSharing();

    final state = await transport.loadState();
    expect(state.manifestFileId, isNull);
    expect(state.snapshotFileId, isNull);
    expect(
      store.calls.sublist(store.calls.length - 2),
      ['delete:file-1', 'delete:file-2'],
    );
  });

  test('buildShareLink uses the manifest file ID', () async {
    final transport = transportFor(FakeDriveFileStore());
    final link = transport.buildShareLink(const PublisherState(
      folderId: 'folder',
      snapshotFileId: 'snapshot',
      manifestFileId: 'manifest-id',
      datasetVersion: 3,
      lastPublishedAt: null,
      lastPublishedHash: null,
      hasUnpublishedChanges: false,
    ));

    expect(link, 'https://expense-ai-830f5.web.app/open?c=manifest-id');
  });
}
