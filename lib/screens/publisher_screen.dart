import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;

import '../sharing/drive_transport.dart';
import '../sharing/sharing_state.dart';

class PublisherScreen extends StatefulWidget {
  const PublisherScreen({super.key});

  @override
  State<PublisherScreen> createState() => _PublisherScreenState();
}

class _PublisherScreenState extends State<PublisherScreen> {
  final DriveTransport _transport = DriveTransport();
  PublisherState? _state;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final state = await _transport.loadState();
    if (mounted) setState(() => _state = state);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _message = _formatError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publish() async {
    await _run(() async {
      final state = _state ?? await _transport.loadState();
      final result = await _transport.publishSnapshot(
        datasetVersion: state.datasetVersion + 1,
      );
      if (mounted) {
        setState(() {
          _state = result.state;
          _message = result.recreatedStoredFile
              ? 'A stored Drive file was missing and was recreated. Share the new link.'
              : 'Published successfully.';
        });
      }
    });
  }

  Future<void> _shareLink() async {
    await _run(() async {
      final state = _state ?? await _transport.loadState();
      await _transport.shareLink(state);
    });
  }

  Future<void> _copyLink() async {
    final state = _state ?? await _transport.loadState();
    final link = _transport.buildShareLink(state);
    if (link == null) {
      if (mounted)
        setState(() => _message = 'Publish data before copying a link.');
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    if (mounted) setState(() => _message = 'Link copied to clipboard.');
  }

  Future<void> _stopSharing() async {
    await _run(() async {
      await _transport.stopSharing();
      await _loadState();
      if (mounted) setState(() => _message = 'Sharing stopped.');
    });
  }

  Future<void> _resetLink() async {
    await _run(() async {
      final state = _state ?? await _transport.loadState();
      final nextVersion = state.datasetVersion + 1;
      await _transport.stopSharing();
      final result =
          await _transport.publishSnapshot(datasetVersion: nextVersion);
      if (mounted) {
        setState(() {
          _state = result.state;
          _message = 'New link created.';
        });
      }
    });
  }

  String _statusText(PublisherState? state) {
    if (state == null || !state.isPublished) return 'Not published';
    if (state.hasUnpublishedChanges) return 'Unpublished changes';
    final publishedAt = state.lastPublishedAt;
    if (publishedAt == null) return 'Published v${state.datasetVersion}';
    return 'Published v${state.datasetVersion}, ${_timeAgo(publishedAt)}';
  }

  String _timeAgo(DateTime value) {
    final elapsed = DateTime.now().toUtc().difference(value.toUtc());
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
    if (elapsed.inDays < 1) return '${elapsed.inHours} hr ago';
    return '${elapsed.inDays} day${elapsed.inDays == 1 ? '' : 's'} ago';
  }

  String _formatError(Object error) {
    if (error is GoogleSignInException) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        return 'Sign-in cancelled.';
      }
      return 'Google sign-in error: ${error.description ?? error}';
    }
    if (error is drive.DetailedApiRequestError) {
      if (error.status == 403) {
        if (error.message?.contains('storageQuotaExceeded') ?? false) {
          return 'Drive storage is full. Free up space, then retry.';
        }
        return 'Drive error 403: ${error.message}. Check storage quota or whether your account allows public sharing.';
      }
      if (error.status == 404) {
        return 'Drive error 404: a stored file was not found. Retry to recreate it.';
      }
      if (error.status == 401)
        return 'Google token expired. Please retry sign-in.';
      return 'Drive error ${error.status}: ${error.message}';
    }
    if (error is http.ClientException)
      return 'Network error: ${error.message}. Retry when connected.';
    return 'Error: $error';
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final canUseLink = state?.isPublished ?? false;
    final errorColor = Theme.of(context).colorScheme.error;
    return Scaffold(
      appBar: AppBar(title: const Text('Expense sharing publisher')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_statusText(state),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (state?.lastPublishedHash != null)
              Text('Last snapshot: ${state!.lastPublishedHash}'),
            if (_message != null) ...[
              const SizedBox(height: 12),
              Text(_message!),
            ],
            const SizedBox(height: 24),
            if (_busy) const LinearProgressIndicator(),
            if (_busy) const SizedBox(height: 16),
            SizedBox(
              height: 54,
              child: FilledButton.icon(
                icon: const Icon(Icons.cloud_upload_outlined),
                style: FilledButton.styleFrom(
                  textStyle: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _busy ? null : _publish,
                label: const Text('Publish now'),
              ),
            ),
            if (canUseLink) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.share_outlined),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy ? null : _shareLink,
                      label: const Text('Share link'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.copy_outlined),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy ? null : _copyLink,
                      label: const Text('Copy link'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.stop_circle_outlined),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: errorColor,
                        side: BorderSide(
                            color: errorColor.withValues(alpha: 0.6)),
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy ? null : _stopSharing,
                      label: const Text('Stop sharing'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.restart_alt),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _busy ? null : _resetLink,
                      label: const Text('Reset link'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
