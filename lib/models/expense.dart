// lib/models/expense.dart

import 'package:uuid/uuid.dart';

class Expense {
  static final Uuid _uuid = Uuid();

  final String id;
  final String name;
  final double amount;
  final DateTime date;
  final String tag;
  final DateTime updatedAt;
  final bool deleted;

  Expense({
    String? id,
    required this.name,
    required this.amount,
    required this.date,
    required this.tag,
    DateTime? updatedAt,
    this.deleted = false,
  })  : id = id ?? _uuid.v4(),
        updatedAt = (updatedAt ?? DateTime.now()).toUtc();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'amount': amount,
      'date': date.toIso8601String(),
      'tag': tag,
      'updatedAt': updatedAt.toUtc().toIso8601String(),
      'deleted': deleted ? 1 : 0,
    };
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'amount': amount,
      'date': date.toIso8601String(),
      'tag': tag,
      'updatedAt': updatedAt.toUtc().toIso8601String(),
      'deleted': deleted,
    };
  }

  Expense copyWith({
    String? name,
    double? amount,
    DateTime? date,
    String? tag,
    DateTime? updatedAt,
    bool? deleted,
  }) {
    return Expense(
      id: id,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      date: date ?? this.date,
      tag: tag ?? this.tag,
      updatedAt: updatedAt ?? this.updatedAt,
      deleted: deleted ?? this.deleted,
    );
  }

  factory Expense.fromMap(Map<String, dynamic> map) {
    return Expense(
      id: map['id'] as String,
      name: map['name'] as String,
      amount: (map['amount'] as num).toDouble(),
      date: DateTime.parse(map['date'] as String),
      tag: map['tag'] as String? ?? 'General',
      updatedAt: DateTime.parse(map['updatedAt'] as String),
      deleted: (map['deleted'] as num? ?? 0) != 0,
    );
  }

  @override
  String toString() {
    return 'Expense{id: $id, name: $name, amount: $amount, date: $date, tag: $tag, updatedAt: $updatedAt, deleted: $deleted}';
  }
}
