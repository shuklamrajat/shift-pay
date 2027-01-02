import 'package:app_core/app_core.dart' show PhoneReminder, ReminderPlan;

import 'time_format.dart';

/// Until three shifts are known, a shift counts as long after ten hours.
const longShiftMinutes = 10 * 60;

/// When to ask "Still on the clock?": an hour past the middle one of the
/// last shifts. The middle one, so a single double shift or a forgotten
/// clock-out from last week doesn't push it back. Never between 10 PM and
/// 8 AM: whoever forgot is asleep by then, and the morning is soon enough.
DateTime clockOutCheckAt(DateTime start, List<int> usualMinutes) {
  final sorted = [...usualMinutes]..sort();
  final at = start.add(Duration(minutes: sorted.length < 3 ? longShiftMinutes : sorted[sorted.length ~/ 2] + 60));
  if (at.hour >= 22) return DateTime(at.year, at.month, at.day + 1, 8);
  if (at.hour < 8) return DateTime(at.year, at.month, at.day, 8);
  return at;
}

ReminderPlan clockOutPlan({required int shiftId, required DateTime start, required List<int> usualMinutes, required DateTime now}) {
  final at = clockOutCheckAt(start, usualMinutes);
  final id = 'clock-$shiftId-${start.millisecondsSinceEpoch}';
  if (!at.isAfter(now)) return ReminderPlan(const [], stillTrue: {id});
  return ReminderPlan([
    PhoneReminder.moment(
      id: id,
      at: at,
      title: 'Still on the clock?',
      body: 'You clocked in at ${clock(start)}. Clock out, or fix the time if you’ve left.',
      open: 'clock',
    ),
  ]);
}
