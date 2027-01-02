// End-to-end: "How was your shift?", Tipwell's reminder, in the real app over
// a real database, with a phone that keeps reminders the way iOS does. The
// closing, denying and clock-change stories all six apps share run in
// Stashbird's test and against real iOS in tool/ios_reminders.
//
// What could go wrong here, written before the code:
//   1. It asks about a night whose shift is already logged.
//   2. Shifts that end after midnight: it asks on the wrong day, or the shift
//      she then logs lands on the wrong day.
//   3. One odd shift (a covered brunch) makes it ask every week from then on.
//   4. Deleting a shift, or undoing that, leaves the wrong night asked.
//   5. Choosing nights in Settings is overruled by what the shifts suggest.
//   6. Tapping it throws away a half-typed shift.
//
// Worked by hand. The ask is half an hour after the middle end time.
//   Fri Nov 6, ends 11 PM                    -> Fridays 11:30 PM
//   + Sat Nov 7, ends 1 AM (middle: 1 AM)    -> 1:30 AM after Fri and Sat
//   + Fri 13 and Sat 14 (11 PM, 10 PM) and a one-off Wed 11 that ends 3 PM:
//     ends 3 PM, 10 PM, 11 PM, 11 PM, 1 AM   -> 11:30 PM on Fri and Sat
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:drift/native.dart';
import 'package:e2e_driver/reminder_world.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tip_tracker/src/app.dart';
import 'package:tip_tracker/src/backup/backup_service.dart';
import 'package:tip_tracker/src/data/repository.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('asked on the nights worked, and only when nothing is logged', (tester) async {
    late final TipsDb db;
    late final ReminderWorld w;
    w = ReminderWorld(
      tester,
      name: 'tipwell: how was your shift?',
      start: DateTime(2026, 11, 6, 23, 5),
      artifacts: artifactRoot,
      app: () => const TipApp(),
      appOverrides: () => [
        appConfigProvider.overrideWithValue(tipsConfig),
        tipsDbProvider.overrideWithValue(db),
        tipRemindersOverride,
        backupDirProvider.overrideWithValue(() async => Directory('${w.root.path}/backups').create(recursive: true)),
      ],
    );
    await w.setUp();
    db = TipsDb(NativeDatabase(File('${w.root.path}/tips.sqlite')));
    final d = w.d, log = w.log;
    List<String> times() => [for (final r in w.phone.held) ReminderWorld.when(r.at)];

    Future<void> fillAndSave(String start, String end, String cash) async {
      await w.type('shift-start', start);
      await w.type('shift-end', end);
      await w.type('shift-cash', cash);
      await d.tapKey('shift-save');
      await d.waitUntil(() => !d.exists('shift-save') || d.exists('shift-error'), 'shift saved');
      if (d.exists('shift-error')) throw StateError('the form refused: ${await d.textOf('shift-error')}');
      await w.settle();
    }

    Future<void> logShift(String start, String end, String cash) async {
      await d.tapKey(d.exists('empty-add-shift') ? 'empty-add-shift' : 'add-shift');
      await fillAndSave(start, end, cash);
    }

    try {
      await w.open();
      for (var i = 0; i < 3; i++) {
        await d.tapKey('onboarding-next');
      }
      await w.type('job-name', 'Harbor Grill');
      await d.tap(find.descendant(of: find.byKey(const Key('tipout-kind')), matching: find.text('None')));
      await w.type('job-wage', '5');
      await d.tapKey('job-save');
      await d.skipTour();
      log.check('nothing asked, no card before a shift', '0 | false', '${w.phone.asked} | ${d.exists('reminder-card')}');
      await logShift('5:00 PM', '11:00 PM', '140');
      log.check('the first shift brings the card', true, d.exists('reminder-card'));
      await w.shots.take('01_card');
      await d.tapKey('reminder-yes');
      await w.settle();
      log.check('the next two Fridays, 30 minutes after her usual end', ['2026-11-13 23:30', '2026-11-20 23:30'], times());

      w.pass(DateTime(2026, 11, 8, 1, 10));
      await w.awayAndBack();
      await logShift('5:00 PM', '1:00 AM', '210');
      final sat = (await db.select(db.shifts).get()).last.day;
      log.check('logged at 1:10 AM, it is Saturday’s shift [2]', '2026-11-07', sat);
      log.check('nights that end after midnight are asked after midnight [2]', ['2026-11-14 01:30', '2026-11-15 01:30', '2026-11-21 01:30', '2026-11-22 01:30'], times());
      log.check('the words', 'How was your shift? / Log it while you remember.', '${w.phone.held.first.title} / ${w.phone.held.first.body}');

      // Friday: she works, and forgets. The app is closed.
      await w.kill();
      w.pass(DateTime(2026, 11, 14, 1, 45));
      log.check('it asks with the app closed', '2026-11-14 01:30 How was your shift?', w.shown());
      w.phone.tap(w.phone.shown.last.r, cold: true);
      w.phone.onLockScreen.add(w.phone.shown.last.r.id);
      await w.open();
      await d.waitFor(find.byKey(const Key('shift-date-label')));
      log.check('a tap opens a new shift on that Friday [2]', 'Fri, Nov 13', await d.textOf('shift-date-label'));
      await w.shots.take('02_tapped');
      await fillAndSave('5:00 PM', '11:00 PM', '155');
      log.check('logging it clears the lock screen [1]', 0, w.phone.onLockScreen.length);
      log.check('the middle end is 11 PM again, so 11:30 PM; tonight is Saturday’s [1, 2]',
          ['2026-11-14 23:30', '2026-11-20 23:30', '2026-11-21 23:30', '2026-11-27 23:30', '2026-11-28 23:30'], times());

      // A covered brunch on Wednesday, and Saturday logged before the ask.
      w.pass(DateTime(2026, 11, 14, 22, 10));
      await w.awayAndBack();
      await d.tapKey('add-shift');
      await d.tapKey('shift-date');
      await d.tap(find.text('11').last);
      await d.tap(find.text('OK'));
      await fillAndSave('10:00 AM', '3:00 PM', '60');
      await logShift('4:00 PM', '10:00 PM', '180');
      const fridaysAndSaturdays = ['2026-11-20 23:30', '2026-11-21 23:30', '2026-11-27 23:30', '2026-11-28 23:30'];
      log.check('tonight is logged and one Wednesday is no habit [1, 3]', fridaysAndSaturdays, times());
      final id = (await db.select(db.shifts).get()).last.id;
      await d.reveal(find.byKey(Key('shift-row-$id')));
      await tester.longPress(find.byKey(Key('shift-row-$id')));
      await tester.pumpAndSettle();
      await d.tapKey('row-delete');
      await w.settle();
      log.check('deleted: tonight is asked again [4]', '2026-11-14 23:30', times().firstOrNull);
      await tester.tap(find.byKey(const Key('undo-delete')));
      await w.settle();
      log.check('Undo: it isn’t [4]', fridaysAndSaturdays, times());

      // A half-typed shift when an old reminder is tapped.
      await d.tapKey('add-shift');
      await w.type('shift-cash', '99');
      w.phone.tap(w.phone.shown.last.r);
      await w.settle();
      log.check('a tap leaves the half-typed shift alone [6]', '99', tester.widget<TextField>(find.byKey(const Key('shift-cash'))).controller!.text);
      await tester.pageBack();
      await tester.pumpAndSettle();
      if (d.exists('discard')) await d.tapKey('discard');

      // Her own nights and time.
      await d.tapKey('tab-settings');
      await d.tapKey('ask-day-4');
      log.check('Thursdays too, because she said so [5]', '2026-11-19 23:30', times().first);
      await d.tapKey('ask-day-6');
      log.check('and no Saturdays', false, times().any((t) => t.startsWith('2026-11-21')));
      await d.tapKey('ask-time');
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final boxes = find.descendant(of: find.byType(Dialog), matching: find.byType(TextField));
      await tester.enterText(boxes.at(0), '10');
      await tester.enterText(boxes.at(1), '15');
      await tester.tap(find.text('AM'));
      await tester.pump();
      await tester.tap(find.text('OK'));
      await w.settle();
      log.check('10:15 AM reads as the morning after', '10:15 AM, the morning after', await d.textOf('ask-time-value'));
      log.check('and is planned so', ['2026-11-20 10:15', '2026-11-21 10:15', '2026-11-27 10:15', '2026-11-28 10:15'], times());
      await w.shots.take('03_settings');
      await w.kill();
      await w.open();
      log.check('her choice outlives a restart', 4, w.phone.held.length);
    } finally {
      await w.finish(db.close);
    }
    w.verify();
  });
}
