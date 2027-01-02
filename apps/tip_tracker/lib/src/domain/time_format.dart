import 'package:app_core/app_core.dart' show parseClock;

String hm(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '${m}m';
  return m == 0 ? '${h}h' : '${h}h ${m.toString().padLeft(2, '0')}m';
}

/// Decimal hours with two places, the form payroll sheets use: 450 -> "7.50".
String decimalHours(int minutes) {
  final hundredths = (minutes * 100 + 30) ~/ 60; // half-up
  return '${hundredths ~/ 100}.${(hundredths % 100).toString().padLeft(2, '0')}';
}

/// Parses what people type for a time. Minutes after midnight or null.
int? parseTimeOfDay(String input) => parseClock(input);
