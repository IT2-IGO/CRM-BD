import 'package:flutter/material.dart';

/// The phone's full-screen "Select range" calendar (start date to end date). Returns null when cancelled.
Future<DateTimeRange?> pickDateRange(BuildContext context, {DateTimeRange? initial}) {
  final now = DateTime.now();
  return showDateRangePicker(
    context: context,
    firstDate: DateTime(now.year - 5),
    lastDate: DateTime(now.year + 1, 12, 31),
    initialDateRange: initial,
    currentDate: now,
    saveText: 'Save',
  );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

/// "7 Dec 2026 – 8 Dec 2026", or a single date when the range is one day.
String formatDateRange(DateTimeRange range) {
  final sameDay = range.start.year == range.end.year && range.start.month == range.end.month && range.start.day == range.end.day;
  return sameDay ? _day(range.start) : '${_day(range.start)} – ${_day(range.end)}';
}
