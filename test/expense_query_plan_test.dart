import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/models/expense_query_plan.dart';

void main() {
  group('ExpenseQueryPlan.fromMap', () {
    test('parses a supported plan and normalizes optional filters', () {
      final plan = ExpenseQueryPlan.fromMap({
        'startDate': '2026-11-01',
        'endDateExclusive': '2026-12-01',
        'tag': '  Food  ',
        'keyword': ' ',
        'metric': 'count',
        'groupBy': 'tag',
      });

      expect(plan.startDate, DateTime(2026, 11));
      expect(plan.endDateExclusive, DateTime(2026, 12));
      expect(plan.tag, 'Food');
      expect(plan.keyword, isNull);
      expect(plan.metric, 'count');
      expect(plan.groupBy, 'tag');
    });

    test('rejects invalid date ranges', () {
      expect(
        () => ExpenseQueryPlan.fromMap({
          'startDate': '2026-12-01',
          'endDateExclusive': '2026-11-01',
          'tag': null,
          'keyword': null,
          'metric': 'total',
          'groupBy': 'none',
        }),
        throwsFormatException,
      );
    });

    test('rejects unsupported query operations', () {
      expect(
        () => ExpenseQueryPlan.fromMap({
          'startDate': '2026-11-01',
          'endDateExclusive': '2026-12-01',
          'tag': null,
          'keyword': null,
          'metric': 'delete',
          'groupBy': 'none',
        }),
        throwsFormatException,
      );
    });
  });
}
