import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/sharing/share_link_handler.dart';

class _EmptyShareLinkSource implements ShareLinkSource {
  @override
  Future<Uri?> getInitialLink() async => null;

  @override
  Stream<Uri> get uriLinkStream => const Stream<Uri>.empty();
}

void main() {
  testWidgets('a queued share link navigates when the app is ready',
      (tester) async {
    const manifestId = 'abcdefghijklmnopqrstuvwxyz123456';
    final handler = ShareLinkHandler(source: _EmptyShareLinkSource());
    final requests = <ShareLinkRequest>[];

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) {
          handler.setReady((request) {
            requests.add(request);
            Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: Text(request.manifestFileId ?? request.errorMessage!),
              ),
            ));
          });
          return const Scaffold(body: Text('Home'));
        },
      ),
    ));

    handler.handleUri(Uri.parse(
      'https://expense-ai-830f5.web.app/open?c=$manifestId',
    ));
    await tester.pumpAndSettle();

    expect(requests, hasLength(1));
    expect(find.text(manifestId), findsOneWidget);
    await handler.dispose();
  });
}
