class OwnerSubscription {
  final String manifestFileId;
  final int datasetVersion;
  final String? lastEtag;
  final DateTime? lastCheckedAt;
  final DateTime? publishedAt;
  final String status;
  final String? lastError;

  const OwnerSubscription({
    required this.manifestFileId,
    required this.datasetVersion,
    required this.lastEtag,
    required this.lastCheckedAt,
    required this.publishedAt,
    required this.status,
    required this.lastError,
  });

  bool get isSharingEnded => status == 'sharingEnded';
}

class SharedExpense {
  final String id;
  final String name;
  final double amount;
  final DateTime date;
  final String tag;
  final DateTime updatedAt;

  const SharedExpense({
    required this.id,
    required this.name,
    required this.amount,
    required this.date,
    required this.tag,
    required this.updatedAt,
  });

  factory SharedExpense.fromJson(Map<String, dynamic> json) {
    return SharedExpense(
      id: json['id'] as String,
      name: json['name'] as String,
      amount: (json['amount'] as num).toDouble(),
      date: DateTime.parse(json['date'] as String),
      tag: json['tag'] as String? ?? 'General',
      updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
    );
  }
}

class OwnerImportResult {
  final OwnerSubscription subscription;
  final bool changed;

  const OwnerImportResult({required this.subscription, required this.changed});
}

class OwnerImportException implements Exception {
  final String message;

  const OwnerImportException(this.message);

  @override
  String toString() => message;
}

class UnsupportedOwnerSchemaException extends OwnerImportException {
  const UnsupportedOwnerSchemaException()
      : super('Update the app to view this data.');
}

class OwnerNetworkException extends OwnerImportException {
  const OwnerNetworkException(String message) : super(message);
}
