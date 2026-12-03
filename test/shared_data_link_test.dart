import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/screens/shared_data_screen.dart';
import 'package:wallet/sharing/owner_models.dart';
import 'package:wallet/sharing/owner_repository.dart';

class _FakeOwnerRepository extends OwnerRepository {
  final OwnerSubscription? existing;
  final Exception? importError;
  final OwnerSubscription? importResult;
  OwnerSubscription? _lastImported;
  int importCount = 0;
  String? importedManifestId;

  _FakeOwnerRepository({
    this.existing,
    this.importError,
    this.importResult,
  });

  @override
  Future<List<OwnerSubscription>> subscriptions() async => [
        if (existing != null) existing!,
        if (importResult != null &&
            importResult!.manifestFileId != existing?.manifestFileId)
          importResult!,
        if (_lastImported != null &&
            _lastImported!.manifestFileId != existing?.manifestFileId &&
            _lastImported!.manifestFileId != importResult?.manifestFileId)
          _lastImported!,
      ];

  @override
  Future<OwnerSubscription?> subscription(String manifestFileId) async =>
      existing?.manifestFileId == manifestFileId ? existing : null;

  @override
  Future<OwnerImportResult> importFromManifestId(
    String manifestFileId, {
    String? ifNoneMatch,
  }) async {
    importCount++;
    importedManifestId = manifestFileId;
    if (importError != null) throw importError!;
    final result = importResult ??
        existing ??
        OwnerSubscription(
          manifestFileId: manifestFileId,
          datasetVersion: 1,
          lastEtag: null,
          lastCheckedAt: DateTime.utc(2026, 1, 1),
          publishedAt: DateTime.utc(2026, 1, 1),
          status: 'active',
          lastError: null,
        );
    _lastImported = result;
    return OwnerImportResult(subscription: result, changed: false);
  }

  @override
  Future<List<SharedExpense>> expenses(String manifestFileId) async => [];
}

OwnerSubscription _subscription(String id, {String status = 'active'}) =>
    OwnerSubscription(
      manifestFileId: id,
      datasetVersion: 3,
      lastEtag: null,
      lastCheckedAt: null,
      publishedAt: null,
      status: status,
      lastError: null,
    );

void main() {
  testWidgets('a link to an existing subscription refreshes and opens its data',
      (tester) async {
    const manifestId = 'abcdefghijklmnopqrstuvwxyz123456';
    final repository = _FakeOwnerRepository(
      existing: _subscription(manifestId),
    );

    await tester.pumpWidget(MaterialApp(
      home: SharedDataScreen(
        manifestFileId: manifestId,
        repository: repository,
      ),
    ));
    await tester.pumpAndSettle();

    expect(repository.importCount, 1);
    expect(repository.importedManifestId, manifestId);
    expect(find.text('Shared expenses'), findsOneWidget);
  });

  testWidgets('a new link imports and shows the shared-data screen',
      (tester) async {
    const manifestId = 'abcdefghijklmnopqrstuvwxyz123456';
    final repository = _FakeOwnerRepository();

    await tester.pumpWidget(MaterialApp(
      home: SharedDataScreen(
        manifestFileId: manifestId,
        repository: repository,
      ),
    ));
    await tester.pumpAndSettle();

    expect(repository.importCount, 1);
    expect(repository.importedManifestId, manifestId);
    expect(find.text('Shared dataset v1'), findsOneWidget);
  });

  testWidgets('an unsupported schema shows an error and retry action',
      (tester) async {
    const manifestId = 'abcdefghijklmnopqrstuvwxyz123456';
    final repository = _FakeOwnerRepository(
      importError: const UnsupportedOwnerSchemaException(),
    );

    await tester.pumpWidget(MaterialApp(
      home: SharedDataScreen(
        manifestFileId: manifestId,
        repository: repository,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Update the app to view this data.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repository.importCount, 2);
  });

  testWidgets('an ended share shows a message and retry action',
      (tester) async {
    const manifestId = 'abcdefghijklmnopqrstuvwxyz123456';
    final repository = _FakeOwnerRepository(
      importResult: _subscription(manifestId, status: 'sharingEnded'),
    );

    await tester.pumpWidget(MaterialApp(
      home: SharedDataScreen(
        manifestFileId: manifestId,
        repository: repository,
      ),
    ));
    await tester.pumpAndSettle();

    expect(
      find.text('Sharing has ended. Last data is kept locally.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
  });
}
