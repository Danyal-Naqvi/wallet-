import 'sharing_state.dart';

class PublishResult {
  final PublisherState state;
  final String shareLink;
  final bool recreatedStoredFile;

  const PublishResult({
    required this.state,
    required this.shareLink,
    required this.recreatedStoredFile,
  });
}

abstract class SharingTransport {
  Future<PublishResult> publishSnapshot({required int datasetVersion});
  Future<void> stopSharing();
}
