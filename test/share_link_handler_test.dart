import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/sharing/share_link_handler.dart';

const _manifestId = 'abcdefghijklmnopqrstuvwxyz123456';
final _shareUri = Uri.parse(
  'https://expense-ai-830f5.web.app/open?c=$_manifestId',
);

class _FakeShareLinkSource implements ShareLinkSource {
  final StreamController<Uri> _controller =
      StreamController<Uri>.broadcast(sync: true);
  Uri? initialLink;
  bool emitInitialOnStream = false;

  @override
  Future<Uri?> getInitialLink() async {
    if (emitInitialOnStream && initialLink != null) {
      _controller.add(initialLink!);
    }
    return initialLink;
  }

  @override
  Stream<Uri> get uriLinkStream => _controller.stream;

  void emit(Uri uri) => _controller.add(uri);

  Future<void> close() => _controller.close();
}

void main() {
  group('parseManifestId', () {
    test('accepts a valid link and trims the ID', () {
      final uri = Uri.parse(
        'https://expense-ai-830f5.web.app/open?c=%20$_manifestId%20',
      );

      expect(ShareLinkHandler.parseManifestId(uri), _manifestId);
    });

    test('rejects a missing c parameter', () {
      expect(
        ShareLinkHandler.parseManifestId(
          Uri.parse('https://expense-ai-830f5.web.app/open'),
        ),
        isNull,
      );
    });

    test('rejects the wrong host', () {
      expect(
        ShareLinkHandler.parseManifestId(
          Uri.parse('https://example.com/open?c=$_manifestId'),
        ),
        isNull,
      );
    });

    test('rejects the wrong path', () {
      expect(
        ShareLinkHandler.parseManifestId(
          Uri.parse('https://expense-ai-830f5.web.app/other?c=$_manifestId'),
        ),
        isNull,
      );
    });

    test('rejects characters outside the Drive ID alphabet', () {
      expect(
        ShareLinkHandler.parseManifestId(
          Uri.parse(
            'https://expense-ai-830f5.web.app/open?c=abcdefghijklmnopqrstu!',
          ),
        ),
        isNull,
      );
    });

    test('rejects IDs that are too short or too long', () {
      expect(
        ShareLinkHandler.parseManifestId(
          Uri.parse(
              'https://expense-ai-830f5.web.app/open?c=abcdefghijklmnopqrs'),
        ),
        isNull,
      );
      expect(
        ShareLinkHandler.parseManifestId(
          Uri.parse(
            'https://expense-ai-830f5.web.app/open?c=${List.filled(61, 'a').join()}',
          ),
        ),
        isNull,
      );
    });
  });

  test('ignores a duplicate link within the deduplication window', () async {
    final source = _FakeShareLinkSource();
    var now = DateTime.utc(2026, 1, 1);
    final handler = ShareLinkHandler(source: source, now: () => now);
    final requests = <ShareLinkRequest>[];
    handler.setReady(requests.add);

    handler.handleUri(_shareUri);
    handler.handleUri(_shareUri);
    expect(requests, hasLength(1));

    now = now.add(const Duration(seconds: 4));
    handler.handleUri(_shareUri);
    expect(requests, hasLength(2));

    await handler.dispose();
    await source.close();
  });

  test(
      'queues a cold-start link until navigation is ready and ignores its duplicate',
      () async {
    final source = _FakeShareLinkSource()
      ..initialLink = _shareUri
      ..emitInitialOnStream = true;
    final handler = ShareLinkHandler(source: source);
    final requests = <ShareLinkRequest>[];

    await handler.start();
    expect(requests, isEmpty);

    handler.setReady(requests.add);
    expect(requests, hasLength(1));
    expect(requests.single.manifestFileId, _manifestId);

    await handler.dispose();
    await source.close();
  });

  test('queues an invalid link until navigation is ready', () async {
    final source = _FakeShareLinkSource();
    final handler = ShareLinkHandler(source: source);
    final requests = <ShareLinkRequest>[];

    handler.handleUri(Uri.parse('https://wrong.example/open'));
    handler.setReady(requests.add);

    expect(requests.single.errorMessage, "This link isn't valid");
    expect(requests.single.manifestFileId, isNull);

    await handler.dispose();
    await source.close();
  });
}
