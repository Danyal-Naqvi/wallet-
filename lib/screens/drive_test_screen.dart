import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/drive_config.dart';
import '../providers/expense_provider.dart';
import '../sharing/manifest_builder.dart';
import '../sharing/drive_file_store.dart';
import '../sharing/google_drive_auth.dart';
import '../sharing/snapshot_builder.dart';

const String _fileName = 'hello.json';
const String _savedFileIdKey = 'drive_test_file_id';

class DriveTestScreen extends StatefulWidget {
  const DriveTestScreen({super.key});

  @override
  State<DriveTestScreen> createState() => _DriveTestScreenState();
}

class _DriveTestScreenState extends State<DriveTestScreen> {
  final GoogleDriveAuth _driveAuth = GoogleDriveAuth();
  final DriveFileStore _fileStore = GoogleDriveFileStore();
  final List<String> _logs = <String>[];
  final TextEditingController _testDataCountController =
      TextEditingController(text: '5000');
  String? _signedInEmail;
  String? _lastFileId;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadSavedFileId();
  }

  @override
  void dispose() {
    _testDataCountController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedFileId() async {
    final preferences = await SharedPreferences.getInstance();
    if (mounted)
      setState(() => _lastFileId = preferences.getString(_savedFileIdKey));
  }

  void _log(String message) {
    if (mounted) setState(() => _logs.insert(0, message));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (error) {
      _log(_formatError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn() async {
    await _run(() async {
      final session = await _driveAuth.authenticate();
      try {
        if (mounted) setState(() => _signedInEmail = session.user.email);
        _log('Signed in as ${session.user.email}. Drive scope authorized.');
      } finally {
        session.close();
      }
    });
  }

  // ignore: unused_element
  Future<void> _uploadTest() async {
    await _run(() async {
      final folderId = await _fileStore.findOrCreateFolder();
      final existingFileId = await _fileStore.findFileId(
        folderId: folderId,
        name: _fileName,
      );
      final uploaded = await _fileStore.uploadFile(
        folderId: folderId,
        name: _fileName,
        bytes: Uint8List.fromList(utf8.encode('{"hello":"world"}')),
        mimeType: 'application/json',
        fileId: existingFileId,
      );
      final fileId = uploaded.id;
      await _fileStore.makePublicReader(fileId);
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_savedFileIdKey, fileId);
      if (mounted) setState(() => _lastFileId = fileId);
      _log(
          'Drive status: uploaded/updated $_fileName in $kExpenseShareFolderName.');
      _log('File ID: $fileId');
      _log('Read URL: ${_maskedUrl(_readUrl(fileId))}');
    });
  }

  // ignore: unused_element
  Future<void> _readTest() async {
    await _run(() async {
      final fileId = _lastFileId ??
          (await SharedPreferences.getInstance()).getString(_savedFileIdKey);
      if (fileId == null || fileId.isEmpty) {
        _log('No saved file ID. Run Upload test first.');
        return;
      }
      final url = _readUrl(fileId);
      final response = await http.get(Uri.parse(url));
      _log('Read status: ${response.statusCode}');
      _log('Response body: ${response.body}');
      final etag = response.headers['etag'];
      _log('ETag: ${etag ?? '(none)'}');
      if (etag == null || etag.isEmpty) {
        _log('Conditional read: skipped because no ETag was returned.');
        return;
      }
      final conditional = await http.get(Uri.parse(url),
          headers: <String, String>{'If-None-Match': etag});
      _log('Conditional read status: ${conditional.statusCode} '
          '(304: ${conditional.statusCode == 304})');
    });
  }

  // ignore: unused_element
  String _readUrl(String fileId) =>
      'https://www.googleapis.com/drive/v3/files/$fileId?alt=media&key=$kDriveApiKey';

  String _maskedUrl(String url) => url.replaceFirst(kDriveApiKey, '***');

  // ignore: unused_element
  Future<void> _copyUrl() async {
    if (_lastFileId == null) {
      _log('No file URL to copy. Run Upload test first.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: _readUrl(_lastFileId!)));
    _log('Full read URL copied to clipboard.');
  }

  // ignore: unused_element
  Future<void> _generateTestData() async {
    await _run(() async {
      final count = int.tryParse(_testDataCountController.text) ?? 5000;
      if (count <= 0) {
        _log('Test data count must be greater than zero.');
        return;
      }
      await context.read<ExpenseProvider>().generateTestData(count: count);
      _log('Generated $count test expenses.');
    });
  }

  // ignore: unused_element
  Future<void> _buildSnapshot() async {
    await _run(() async {
      final stopwatch = Stopwatch()..start();
      final snapshot = await SnapshotBuilder().build();
      stopwatch.stop();
      final manifest = ManifestBuilder.build(
        datasetVersion: 1,
        snapshot: snapshot,
      );
      _log('Snapshot records: ${snapshot.recordCount}');
      _log('Raw size: ${snapshot.rawSizeBytes} bytes');
      _log('Gzipped size: ${snapshot.gzippedSizeBytes} bytes');
      _log('SHA-256: ${snapshot.sha256}');
      _log('Build time: ${stopwatch.elapsedMilliseconds} ms');
      _log('Manifest: ${jsonEncode(manifest)}');
    });
  }

  // ignore: unused_element
  Future<void> _removeTestData() async {
    await _run(() async {
      final count =
          await context.read<ExpenseProvider>().removeGeneratedTestData();
      _log('Removed $count generated test expenses.');
    });
  }

  String _formatError(Object error) {
    if (error is drive.DetailedApiRequestError) {
      return 'Drive error ${error.status}: ${error.message}';
    }
    if (error is http.ClientException) return 'Network error: ${error.message}';
    return 'Error: $error';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Drive round-trip test')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SizedBox(
              height: 54,
              child: FilledButton.icon(
                onPressed: _busy ? null : _signIn,
                icon: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.login_rounded),
                label: Text(_busy ? 'Signing in...' : 'Sign in'),
                style: FilledButton.styleFrom(
                  textStyle: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            /*
            FilledButton(onPressed: _busy ? null : _uploadTest, child: const Text('Upload test')),
            FilledButton(onPressed: _busy ? null : _readTest,
                child: const Text('Read test (no sign-in)')),
            OutlinedButton(onPressed: _busy ? null : _copyUrl, child: const Text('Copy URL')),
            FilledButton.tonal(
              onPressed: _busy ? null : _generateTestData,
              child: const Text('Generate test data'),
            ),
            FilledButton.tonal(
              onPressed: _busy ? null : _buildSnapshot,
              child: const Text('Build snapshot'),
            ),
            OutlinedButton(
              onPressed: _busy ? null : _removeTestData,
              child: const Text('Remove test data'),
            ),
            */
            // TextField(
            //   controller: _testDataCountController,
            //   keyboardType: TextInputType.number,
            //   decoration: const InputDecoration(labelText: 'Test data count'),
            // ),
            const SizedBox(height: 16),
            if (_signedInEmail != null)
              Card(
                child: ListTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.account_circle_outlined),
                  ),
                  title: const Text('Signed in'),
                  subtitle: Text(_signedInEmail!),
                ),
              ),
            if (_logs.isNotEmpty) const SizedBox(height: 8),
            Expanded(
              child: Card(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    _logs.isEmpty ? 'No results yet.' : _logs.join('\n\n'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
