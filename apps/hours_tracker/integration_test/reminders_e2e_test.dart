// End-to-end: "Still on the clock?", Wagebird's one reminder, in the real app
// over a real database, with a phone that keeps reminders the way iOS does.
// The closing, denying and clock-change stories all six apps share run in
// Stashbird's test and against real iOS in tool/ios_reminders.
//
// What could go wrong here, written before the code:
//   1. It asks for permission at launch, or before a reminder is any use.
//   2. It fires although the person clocked out (or deleted the shift).
//   3. Moving the clock-in time leaves the old reminder behind.
//   4. One forgotten clock-out or a double shift stretches "usual" so far
//      that the reminder comes hours late from then on.
//   5. Two jobs with different hours share one idea of "usual".
//   6. It rings in the middle of the night.
//   7. Opening the app to look clears it although the clock still runs, or
//      clocking out leaves it on the lock screen.
//
// Expected times, worked by hand. Until three shifts are known: 10 h.
// After that: the middle one of the last ten, plus an hour.
//   Nov 10, in 9:00 AM                         -> 7:00 PM
//   Shifts of 8 h, 8 h, 8 h and 16 h           -> middle 8 h, so 9 h
//   Nov 11, in 8:00 AM -> 5:00 PM; moved to 9:30 AM -> 6:30 PM
//   Bar, its first shift, in 6:00 PM           -> 4:00 AM, held to 8:00 AM
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:drift/native.dart';
import 'package:e2e_driver/reminder_world.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hours_tracker/src/app.dart';
import 'package:hours_tracker/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a forgotten clock-out is caught, and nothing else is said', (tester) async {
    late final HoursDb db;
    final w = ReminderWorld(
      tester,
      name: 'wagebird: still on the clock?',
      start: DateTime(2026, 11, 10, 9),
      artifacts: artifactRoot,
      app: () => const HoursApp(),
      appOverrides: () => [
        appConfigProvider.overrideWithValue(hoursConfig),
        hoursDbProvider.overrideWithValue(db),
        hoursRemindersOverride,
      ],
    );
    await w.setUp();
    db = HoursDb(NativeDatabase(File('${w.root.path}/hours.sqlite')));
    final d = w.d, log = w.log;
    String ask(String time) => 'Still on the clock? / You clocked in at $time. Clock out, or fix the time if you’ve left.';

    Future<void> addShift(String date, String start, String end) async {
      await d.tapKey('add-shift');
      await w.type('shift-date', date);
      await w.type('shift-start', start);
      await w.type('shift-end', end);
      await d.tapKey('save-shift');
      await d.waitUntil(() => !d.exists('save-shift'), 'shift $date saved');
      await w.settle();
    }

    Future<void> clockIn(DateTime t) async {
      w.pass(t);
      await d.tapKey('clock-in');
      await d.waitFor(find.byKey(const Key('clock-banner-open')));
      await w.settle();
    }

    try {
      await w.open();
      for (var i = 0; i < 3; i++) {
        await d.tapKey('onboarding-next');
      }
      await d.tapKey('add-first-job');
      await w.type('job-name', 'Warehouse');
      await w.type('job-rate', '20.00');
      await d.tapKey('save-job');
      await d.skipTour();
      log.check('nothing asked at launch, no card while off the clock [1]', '0 | false', '${w.phone.asked} | ${d.exists('reminder-card')}');

      await clockIn(DateTime(2026, 11, 10, 9));
      log.check('clocking in brings the card, not iOS’s question [1]', '0 | true', '${w.phone.asked} | ${d.exists('reminder-card')}');
      await w.shots.take('01_card');
      await d.tapKey('reminder-yes');
      await w.settle();
      log.check('on: one reminder, 10 hours out', '2026-11-10 19:00 ${ask('9:00 AM')}', w.held());

      // She leaves at 5 and forgets. The app is closed.
      await w.kill();
      w.pass(DateTime(2026, 11, 10, 19, 5));
      log.check('it shows with the app closed', '2026-11-10 19:00 Still on the clock?', w.shown());
      w.phone.tap(w.phone.shown.last.r, cold: true);
      w.phone.onLockScreen.add(w.phone.shown.last.r.id);
      await w.open();
      log.check('a tap lands where Clock out is', true, find.byKey(const Key('clock-out')).hitTestable().evaluate().isNotEmpty);
      log.check('looking doesn’t clear it while the clock runs [7]', 1, w.phone.onLockScreen.length);
      log.check('and it isn’t asked a second time', '', w.held());
      await d.tapKey('clock-banner-open');
      await w.type('shift-end', '5:00 PM');
      await d.tapKey('save-shift');
      await d.waitUntil(() => !d.exists('save-shift'), 'shift fixed');
      await w.settle();
      log.check('fixing the time clears it [7]', '0 | ', '${w.phone.onLockScreen.length} | ${w.held()}');
      log.check('the pay is right again: 8 h', '8h', await d.textOf('week-hours'));

      // Three ordinary shifts and one double: the double doesn't stretch it.
      await addShift('11/09/2026', '8:00 AM', '4:00 PM');
      await addShift('11/06/2026', '8:00 AM', '4:00 PM');
      await addShift('11/05/2026', '6:00 AM', '10:00 PM');
      await clockIn(DateTime(2026, 11, 11, 8));
      log.check('usual 8 h, in spite of a 16 h double: 5 PM [4]', '2026-11-11 17:00 ${ask('8:00 AM')}', w.held());
      await d.tapKey('clock-banner-open');
      await w.type('shift-start', '9:30 AM');
      await d.tapKey('save-shift');
      await d.waitUntil(() => !d.exists('save-shift'), 'start moved');
      await w.settle();
      log.check('a later start moves it; the old time is gone [3]', '2026-11-11 18:30 ${ask('9:30 AM')}', w.held());
      await d.tapKey('clock-banner-open');
      await d.tapKey('delete-shift');
      await d.tapKey('confirm-ok');
      await w.settle();
      log.check('deleting the shift leaves nothing [2]', '', w.held());
      await clockIn(DateTime(2026, 11, 11, 10));
      w.pass(DateTime(2026, 11, 11, 17, 30));
      await d.tapKey('clock-out');
      await d.waitFor(find.byKey(const Key('clock-in')));
      await w.settle();
      w.pass(DateTime(2026, 11, 11, 23));
      log.check('clocked out in time: silence [2]', '1 | ', '${w.phone.shown.length} | ${w.held()}');

      // A second job with its own hours.
      await d.tapKey('tab-jobs');
      await d.tapKey('add-job');
      await d.waitFor(find.byKey(const Key('offer-pro_annual')));
      await d.tapKey('offer-pro_annual');
      await d.waitFor(find.byKey(const Key('job-name')));
      await w.type('job-name', 'Bar');
      await w.type('job-rate', '15.00');
      await d.tapKey('save-job');
      await d.waitFor(find.byKey(const Key('job-switcher')));
      await clockIn(DateTime(2026, 11, 13, 18));
      log.check('Bar has no “usual” yet: 10 h is 4 AM, so 8 AM [5, 6]', '2026-11-14 08:00 ${ask('6:00 PM')}', w.held());

      // Off in Settings, and back.
      await d.tapKey('open-settings');
      await d.reveal(find.byKey(const Key('settings-reminders')));
      log.check('Settings says when', 'Next one: tomorrow at 8:00 AM', await d.textOf('settings-reminders-line'));
      await w.shots.take('02_settings');
      await d.tapKey('settings-reminders');
      log.check('off: nothing held', '', w.held());
      await d.tapKey('settings-reminders');
      log.check('on again: back, and iOS isn’t asked twice', '1 | 1', '${w.phone.asked} | ${w.phone.held.length}');
    } finally {
      await w.finish(db.close);
    }
    w.verify();
  });
}
