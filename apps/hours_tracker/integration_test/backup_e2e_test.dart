// End-to-end: a person backs up a week of shifts, keeps working, then has to
// bring the backup back, and on the way tries files that must be refused.
//
// What could go wrong, written down before the code (the shared list is in
// packages/app_core/docs/backup-failure-modes.md):
//   1. The saved file misses a table or a column, so a restore loses pay rules.
//   2. Cancel on the preview still replaces the data.
//   3. Restore leaves the shifts added after the backup, or doubles them.
//   4. The screen keeps showing the old week after a restore.
//   5. A photo, another app's backup, an edited file or one from a newer
//      version is accepted and wipes the data.
//   6. No way back after restoring the wrong file (no safety copy).
//   7. Rows restored with new ids, so the next shift saved clashes.
// Leaves result.json and the backup file that was restored (wagebird-backup.json).
//
// Run: tool/run_e2e.sh
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:e2e_driver/e2e_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hours_tracker/src/app.dart';
import 'package:hours_tracker/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-backup');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Wagebird backup: save, keep working, restore, refuse bad files, undo', (tester) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    Motion.ambient = false; // endless decorative loops would block pumpAndSettle
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('hours_tracker: backup, restore, refusals, undo', '$artifactRoot/backup');
    final tmp = await Directory.systemTemp.createTemp('hours_tracker_backup');
    final backups = Directory('${tmp.path}/backups');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = HoursDb(NativeDatabase(File('${tmp.path}/app.sqlite')));
    final clock = TestClock(DateTime(2026, 11, 13, 18));
    final sharer = RecordingFileSharer();
    Uint8List? toPick;
    final d = E2eDriver(tester);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          appConfigProvider.overrideWithValue(hoursConfig),
          hoursDbProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(clock.call),
          fileSharerProvider.overrideWithValue(sharer),
          exportDirProvider.overrideWithValue(() async => tmp),
          reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
          coreBackupDirProvider.overrideWithValue(() async => backups.create(recursive: true)),
          coreBackupPickerProvider.overrideWithValue(() async => toPick),
          hoursBackupOverride,
        ],
        child: const HoursApp(),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> addShift(String date, String start, String end) async {
      await d.tapKey('add-shift');
      await d.type('shift-date', date);
      await d.type('shift-start', start);
      await d.type('shift-end', end);
      await d.tapKey('save-shift');
      await d.waitUntil(() => !d.exists('save-shift'), 'shift $date $start saved');
    }

    Future<void> openBackup() async {
      await d.tapKey('open-settings');
      await d.tapKey('settings-backup');
      await d.waitFor(find.byKey(const Key('backup-save')));
    }

    Future<void> backToWeek() async {
      while (!d.exists('add-shift')) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
    }

    Future<String> refusal(Uint8List bytes) async {
      toPick = bytes;
      await d.tapKey('backup-restore-file');
      await d.waitFor(find.byKey(const Key('restore-refused')));
      final why = await d.textOf('restore-refused-reason');
      await d.tap(find.text('OK'));
      return why;
    }

    Future<List<String>> shiftsInDb() async => [
      for (final s in await (db.select(db.shifts)..orderBy([(s) => OrderingTerm(expression: s.start)])).get())
        '${s.id} ${s.start.toIso8601String().substring(0, 16)}',
    ];

    try {
      for (var i = 0; i < 3; i++) {
        await d.tapKey('onboarding-next');
      }
      await d.tapKey('add-first-job');
      await d.type('job-name', 'Warehouse');
      await d.type('job-rate', '20.00');
      await d.tapKey('save-job');
      await d.waitFor(find.byKey(const Key('add-shift')));
      await d.skipTour();
      // A week of shifts, one of them overnight.
      await addShift('2026-11-09', '08:00', '16:30');
      await addShift('2026-11-10', '22:00', '06:00');
      await addShift('2026-11-12', '09:00', '17:00');
      log.check('week before the backup', '24h 30m', await d.textOf('week-hours'));

      // Settings > Backup and restore: nothing saved yet.
      await openBackup();
      log.check('no backup yet', 'No backup yet', (await d.textsIn('backup-status')).split(' | ').first);
      await d.tapKey('backup-save');
      await d.waitUntil(() => sharer.shared.length == 1, 'backup handed to the share sheet');
      final saved = log.keep(sharer.shared.single, 'wagebird-backup.json');
      final doc = jsonDecode(saved.readAsStringSync()) as Map<String, dynamic>;
      final tables = (doc['data'] as Map)['tables'] as Map;
      log.check('backup names the app', 'wagebird', doc['app']);
      log.check('backup holds every table', ['jobs', 'shifts'], tables.keys.toList());
      log.check(
        'backup holds the job and its three shifts',
        [1, 3],
        [(tables['jobs']['rows'] as List).length, (tables['shifts']['rows'] as List).length],
      );
      log.check(
        'backup keeps every job column (pay rules included)',
        true,
        (tables['jobs']['columns'] as List).toSet().containsAll([
          'rate_cents',
          'daily_limit_min',
          'weekly_limit_min',
          'ot_pct',
        ]),
      );
      log.check('status shows the backup just made', true, (await d.textsIn('backup-status')).contains('Today'));
      final before = await shiftsInDb();
      await backToWeek();

      // Life goes on: one more shift, and Wednesday deleted by mistake.
      clock.now = DateTime(2026, 11, 14, 9);
      await addShift('2026-11-13', '10:00', '14:00');
      final wed = (await db.select(db.shifts).get()).firstWhere((s) => s.start.day == 12);
      await d.tap(find.byKey(Key('shift-${wed.id}')));
      await d.tapKey('delete-shift');
      await d.tapKey('confirm-ok');
      await d.waitFor(find.byKey(const Key('add-shift')));
      log.check('week after the mistake', '20h 30m', await d.textOf('week-hours'));
      final afterMistake = await shiftsInDb();

      // Files that must be refused, and leave everything as it is.
      await openBackup();
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 not a backup'));
      log.check('a PDF is refused', 'This isn’t a Wagebird backup file.', await refusal(pdf));
      final other = Map<String, dynamic>.from(doc)
        ..['app'] = 'wrenchnote'
        ..['appName'] = 'Wrenchnote';
      log.check(
        'another app’s backup is refused, naming it',
        'This backup is from Wrenchnote, not Wagebird.',
        await refusal(Uint8List.fromList(utf8.encode(jsonEncode(other)))),
      );
      final newer = Map<String, dynamic>.from(doc)..['schemaVersion'] = 99;
      log.check(
        'a backup from a newer version is refused',
        true,
        (await refusal(Uint8List.fromList(utf8.encode(jsonEncode(newer))))).contains('Update the app'),
      );
      final edited = saved.readAsStringSync().replaceFirst('"Warehouse"', '"Warehous3"');
      log.check(
        'an edited backup is refused',
        true,
        (await refusal(Uint8List.fromList(utf8.encode(edited)))).contains('damaged or was changed'),
      );
      log.check('refused files changed nothing', afterMistake, await shiftsInDb());

      // The real file: preview first, Cancel keeps today's data.
      // The same story as the first App Store version saved it.
      toPick = Uint8List.fromList(firstVersionBackup('wagebird-0.2.0.json', saved.readAsBytesSync()));
      await d.tapKey('backup-restore-file');
      await d.waitFor(find.byKey(const Key('restore-preview')));
      log.check(
        'preview counts what the file holds',
        'It holds 1 job, 3 shifts.',
        await d.textOf('restore-preview-counts'),
      );
      await d.tapKey('restore-cancel');
      log.check('Cancel changes nothing', afterMistake, await shiftsInDb());

      // Replace: exactly the three shifts of the backup, with their ids.
      await d.tapKey('backup-restore-file');
      await d.waitFor(find.byKey(const Key('restore-preview')));
      await d.tapKey('restore-confirm');
      await d.waitFor(find.byKey(const Key('backup-snack')));
      log.check('restore brings back exactly the backed-up shifts, same ids', before, await shiftsInDb());
      final rows = [for (final b in (backups.listSync().whereType<File>())) b.uri.pathSegments.last]..sort();
      log.check('a safety copy of the replaced data was kept', true, rows.any((n) => n.startsWith('wagebird-safety-')));
      await backToWeek();
      await tester.pumpAndSettle();
      log.check('the week redraws with the restored shifts', '24h 30m', await d.textOf('week-hours'));

      // A new shift after the restore gets a fresh id, no clash.
      await addShift('2026-11-13', '10:00', '12:00');
      final ids = [for (final s in await db.select(db.shifts).get()) s.id];
      log.check('new shift after restore has a new id', ids.length, ids.toSet().length);

      // Restored the wrong one? The safety copy takes it back.
      await openBackup();
      final safety = backups.listSync().whereType<File>().firstWhere(
        (f) => f.uri.pathSegments.last.startsWith('wagebird-safety-'),
      );
      await d.tap(
        find.descendant(
          of: find.byKey(Key('backup-row-${safety.uri.pathSegments.last}')),
          matching: find.text('Restore'),
        ),
      );
      await d.waitFor(find.byKey(const Key('restore-preview')));
      log.check('safety copy preview', 'It holds 1 job, 3 shifts.', await d.textOf('restore-preview-counts'));
      await d.tapKey('restore-confirm');
      await d.waitFor(find.byKey(const Key('backup-snack')));
      log.check('safety copy brings back the state before the restore', afterMistake, await shiftsInDb());
      await backToWeek();
    } catch (e, st) {
      log.check('no exception', 'none', '$e\n$st');
    }
    log.write();
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/backup/result.json');
  });
}
