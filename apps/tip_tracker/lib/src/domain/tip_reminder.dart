// When to ask "How was your shift?". Written for docs/reminders.md.
import 'package:app_core/app_core.dart' show PhoneReminder, ReminderPlan;

import 'periods.dart';

/// Which nights to ask about, and at what time.
class AskTimes {
  const AskTimes(this.weekdays, this.minute);

  /// DateTime.monday ... DateTime.sunday: the days a shift starts.
  final Set<int> weekdays;

  /// Minutes after midnight. Before [morningAfter] it means the night after
  /// the shift's own day: 1:30 AM for a Friday shift is Saturday 1:30 AM.
  final int minute;
}

/// Noon: any earlier time is the morning after.
const morningAfter = 12 * 60;

/// Without any known end time: half past ten.
const _lateEvening = 22 * 60 + 30;

/// What a person's own shifts suggest: the weekdays worked at least twice in
/// the last four weeks (any, while there are fewer than five days of them), half an
/// hour after the usual end.
AskTimes usualAskTimes(Iterable<({String day, int? start, int? end})> shifts, DateTime now) {
  final from = addDays(dateOnly(now), -28);
  final recent = [for (final s in shifts) if (!parseDay(s.day).isBefore(from)) s];
  final perDay = <int, Set<String>>{};
  for (final s in recent) {
    perDay.putIfAbsent(parseDay(s.day).weekday, () => {}).add(s.day);
  }
  final few = {for (final s in recent) s.day}.length < 5;
  final days = {for (final e in perDay.entries) if (few || e.value.length >= 2) e.key};
  final ends = [for (final s in recent) if (s.end != null) s.end! <= (s.start ?? 0) ? s.end! + 1440 : s.end!]..sort();
  if (ends.isEmpty) return AskTimes(days, _lateEvening);
  final at = ((ends[ends.length ~/ 2] + 30) / 15).ceil() * 15;
  // A lunch shift that ends at 11 AM would read as "the morning after".
  return AskTimes(days, at >= 1440 ? at % 1440 : (at < morningAfter ? morningAfter : at));
}

/// The moment to ask about a shift on [day].
DateTime askAt(DateTime day, int minute) => DateTime(day.year, day.month, day.day + (minute < morningAfter ? 1 : 0), minute ~/ 60, minute % 60);

/// Two weeks ahead, one by one, skipping every day that has a shift.
ReminderPlan tipPlan({required AskTimes times, required Set<String> loggedDays, required DateTime now}) {
  final upcoming = <PhoneReminder>[];
  final stillTrue = <String>{};
  for (var i = -2; i <= 14; i++) {
    final day = addDays(dateOnly(now), i);
    final key = dayKey(day);
    if (!times.weekdays.contains(day.weekday) || loggedDays.contains(key)) continue;
    final at = askAt(day, times.minute);
    final id = 'tips-$key';
    if (!at.isAfter(now)) {
      stillTrue.add(id);
      continue;
    }
    upcoming.add(PhoneReminder.clock(
      id: id,
      at: at,
      title: 'How was your shift?',
      body: 'Log it while you remember.',
      open: 'log:$key',
    ));
  }
  return ReminderPlan(upcoming, stillTrue: stillTrue);
}
