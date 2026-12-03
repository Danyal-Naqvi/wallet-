import 'dart:async';
import 'dart:collection';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../config/drive_config.dart';

abstract class ShareLinkSource {
  Future<Uri?> getInitialLink();

  Stream<Uri> get uriLinkStream;
}

class AppLinksSource implements ShareLinkSource {
  final AppLinks _appLinks;

  AppLinksSource({AppLinks? appLinks}) : _appLinks = appLinks ?? AppLinks();

  @override
  Future<Uri?> getInitialLink() => _appLinks.getInitialLink();

  @override
  Stream<Uri> get uriLinkStream => _appLinks.uriLinkStream;
}

class ShareLinkRequest {
  final String? manifestFileId;
  final String? errorMessage;

  const ShareLinkRequest({
    this.manifestFileId,
    this.errorMessage,
  });
}

class ShareLinkHandler {
  static final RegExp _manifestIdPattern = RegExp(r'^[A-Za-z0-9_-]{20,60}$');

  final ShareLinkSource _source;
  final DateTime Function() _now;
  final Duration _duplicateWindow;
  final Queue<ShareLinkRequest> _pendingRequests = Queue<ShareLinkRequest>();

  StreamSubscription<Uri>? _linkSubscription;
  void Function(ShareLinkRequest request)? _onReady;
  String? _lastLink;
  DateTime? _lastLinkAt;
  bool _started = false;
  bool _disposed = false;

  ShareLinkHandler({
    ShareLinkSource? source,
    DateTime Function()? now,
    Duration duplicateWindow = const Duration(seconds: 3),
  })  : _source = source ?? AppLinksSource(),
        _now = now ?? DateTime.now,
        _duplicateWindow = duplicateWindow;

  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _linkSubscription = _source.uriLinkStream.listen(
      handleUri,
      onError: (Object error) {
        debugPrint('Share link stream failed: $error');
      },
    );
    try {
      final initialLink = await _source.getInitialLink();
      if (initialLink != null) handleUri(initialLink);
    } on Exception catch (error, stackTrace) {
      debugPrint('Could not read the initial share link: $error\n$stackTrace');
    }
  }

  void setReady(void Function(ShareLinkRequest request) onReady) {
    _onReady = onReady;
    while (_pendingRequests.isNotEmpty) {
      _onReady!(_pendingRequests.removeFirst());
    }
  }

  void handleUri(Uri uri) {
    if (_disposed) return;

    final link = uri.toString();
    final now = _now();
    final elapsed = _lastLinkAt == null ? null : now.difference(_lastLinkAt!);
    if (link == _lastLink &&
        elapsed != null &&
        elapsed >= Duration.zero &&
        elapsed <= _duplicateWindow) {
      return;
    }
    _lastLink = link;
    _lastLinkAt = now;

    final manifestFileId = parseManifestId(uri);
    _dispatch(ShareLinkRequest(
      manifestFileId: manifestFileId,
      errorMessage: manifestFileId == null ? "This link isn't valid" : null,
    ));
  }

  static String? parseManifestId(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host != kShareLinkHost ||
        uri.path != '/open') {
      return null;
    }
    final values = uri.queryParametersAll['c'];
    if (values == null || values.length != 1) return null;
    final manifestFileId = values.single.trim();
    if (!_manifestIdPattern.hasMatch(manifestFileId)) return null;
    return manifestFileId;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _linkSubscription?.cancel();
    _pendingRequests.clear();
    _onReady = null;
  }

  void _dispatch(ShareLinkRequest request) {
    final onReady = _onReady;
    if (onReady == null) {
      _pendingRequests.add(request);
    } else {
      onReady(request);
    }
  }
}
