class ExpenseQueryPlan {
  final DateTime startDate;
  final DateTime endDateExclusive;
  final String? tag;
  final String? keyword;
  final String metric;
  final String groupBy;

  const ExpenseQueryPlan({
    required this.startDate,
    required this.endDateExclusive,
    required this.tag,
    required this.keyword,
    required this.metric,
    required this.groupBy,
  });

  factory ExpenseQueryPlan.fromMap(Map<Object?, Object?> map) {
    final startDateText = map['startDate'];
    final endDateText = map['endDateExclusive'];
    final metric = map['metric'];
    final groupBy = map['groupBy'];
    final tag = map['tag'];
    final keyword = map['keyword'];

    if (startDateText is! String ||
        endDateText is! String ||
        metric is! String ||
        groupBy is! String ||
        (tag != null && tag is! String) ||
        (keyword != null && keyword is! String)) {
      throw const FormatException('The AI returned an invalid query plan.');
    }

    final startDate = DateTime.tryParse(startDateText);
    final endDate = DateTime.tryParse(endDateText);
    if (startDate == null ||
        endDate == null ||
        !_isDateOnly(startDateText) ||
        !_isDateOnly(endDateText) ||
        !startDate.isBefore(endDate)) {
      throw const FormatException('The AI returned an invalid date range.');
    }

    const allowedMetrics = {'total', 'count', 'average'};
    const allowedGroupings = {'none', 'tag', 'day', 'month'};
    if (!allowedMetrics.contains(metric) ||
        !allowedGroupings.contains(groupBy)) {
      throw const FormatException('The AI returned an unsupported query.');
    }

    final normalizedTag = tag is String ? tag.trim() : null;
    final normalizedKeyword = keyword is String ? keyword.trim() : null;
    return ExpenseQueryPlan(
      startDate: startDate,
      endDateExclusive: endDate,
      tag:
          normalizedTag == null || normalizedTag.isEmpty ? null : normalizedTag,
      keyword: normalizedKeyword == null || normalizedKeyword.isEmpty
          ? null
          : normalizedKeyword,
      metric: metric,
      groupBy: groupBy,
    );
  }

  static bool _isDateOnly(String value) =>
      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value);
}
