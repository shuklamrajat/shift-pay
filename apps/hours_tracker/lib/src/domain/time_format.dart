import 'package:app_core/app_core.dart' show PhoneFormat, parseClock;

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

String isoDate(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// "2:30 PM" or "14:30", and "Fri, Nov 20" or "Fri 20 Nov": the phone's way.
String clock(DateTime d) => PhoneFormat.current.time(d);

String dayLabel(DateTime d) => PhoneFormat.current.weekdayDate(d);

DateTime? parseIsoDate(String s) {
  final m = RegExp(r'^\s*(\d{4})-(\d{1,2})-(\d{1,2})\s*$').firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), d = int.parse(m.group(3)!);
  final dt = DateTime(y, mo, d);
  if (dt.year != y || dt.month != mo || dt.day != d) return null; // e.g. 2026-02-30
  return dt;
}

/// Parses what people type for a time. Minutes after midnight or null.
int? parseTimeOfDay(String input) => parseClock(input);
