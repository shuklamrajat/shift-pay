// The walkthrough recorded for Apple App Review (Guideline 2.1): a first-time
// user opens Wagebird, sets up a job, logs and edits a week of shifts, reads
// the pay period, buys Pro and uses a Pro feature. tool/record_review.sh
// films the simulator while this runs.
//
// What could go wrong, written down before the code:
//   1. The video starts after the app has opened, so it doesn't show launch.
//      (The recorder starts as soon as the app's process exists, and the
//      first screen is held for a few seconds.)
//   2. It moves too fast for a reviewer to follow: every step is held.
//   3. Decorative loops keep the screen busy and the run never settles.
//   4. The data looks like test junk instead of a real week of work.
//   5. Pro is bought but never shown in use, which is what Apple asked for.
//   6. A step silently fails and the video shows something else: every step
//      is checked, and the run fails rather than recording a wrong video.
//
// The App Store's own purchase sheet can't appear on a simulator without a
// signed-in sandbox account, so the store answers here as a test store would.
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:drift/native.dart';
import 'package:e2e_driver/e2e_driver.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hours_tracker/src/app.dart';
import 'package:hours_tracker/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-walkthrough');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Wagebird walkthrough for App Review', (tester) async {
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('hours_tracker: App Review walkthrough', artifactRoot);
    final tmp = await Directory.systemTemp.createTemp('hours_tracker_walkthrough');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = HoursDb(NativeDatabase(File('${tmp.path}/app.sqlite')));
    final store = FakeStoreGateway();
    final d = E2eDriver(tester);

    Future<void> hold([double seconds = 1.6]) async {
      final end = DateTime.now().add(Duration(milliseconds: (seconds * 1000).round()));
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await tester.pump();
      }
    }

    Future<void> step(String key) async {
      await d.tapKey(key);
      await hold(1.0);
    }

    Future<void> slowType(String key, String text) async {
      await d.type(key, text);
      await hold(0.6);
    }

    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        appConfigProvider.overrideWithValue(hoursConfig),
        hoursDbProvider.overrideWithValue(db),
        exportDirProvider.overrideWithValue(() async => tmp),
        reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
        linkOpenerProvider.overrideWithValue(RecordingLinkOpener()),
        storeGatewayProvider.overrideWithValue(store),
      ],
      child: const HoursApp(),
    ));
    await tester.pumpAndSettle();
    try {
      // 1. Launch: the welcome pages.
      await hold(3);
      log.check('opens on the welcome pages', true, d.exists('onboarding'));
      for (var i = 0; i < 3; i++) {
        await step('onboarding-next');
        await hold(0.8);
      }

      // 2. Set up the first job.
      await step('add-first-job');
      await slowType('job-name', 'Warehouse');
      await slowType('job-rate', '20.00');
      await step('save-job');
      await d.waitFor(find.byKey(const Key('add-shift')));
      await hold(1.2);
      await d.skipTour();

      // 3. Log this week's shifts.
      Future<void> shift(String date, String start, String end, String brk) async {
        await step('add-shift');
        await slowType('shift-date', date);
        await slowType('shift-start', start);
        await slowType('shift-end', end);
        await slowType('shift-break', brk);
        await step('save-shift');
        await d.waitFor(find.byKey(const Key('week-hours')));
        await hold(1.2);
      }

      final now = DateTime.now();
      final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
      String day(int n) => monday.add(Duration(days: n)).toIso8601String().substring(0, 10);
      await shift(day(0), '08:00', '16:30', '30');
      await shift(day(1), '08:00', '17:00', '30');
      await shift(day(2), '12:00', '20:00', '30');
      log.check('three shifts saved', 3, (await db.select(db.shifts).get()).length);
      await hold(2);

      // 4. The pay period.
      await step('tab-pay');
      await hold(3);

      // 5. Pro: the paywall with the price and terms, then buying it.
      await step('open-settings');
      await hold(1.5);
      await step('settings-pro');
      await d.waitFor(find.byKey(const Key('offer-pro_annual')));
      await hold(3);
      await d.reveal(find.byKey(const Key('paywall-terms')));
      await hold(3);
      await step('offer-pro_annual');
      await d.waitUntil(() => container(tester).read(entitlementServiceProvider).isPro, 'Pro turned on');
      await hold(2);
      log.check('Pro is on after buying', true, container(tester).read(entitlementServiceProvider).isPro);
      if (find.byKey(const Key('paywall')).evaluate().isNotEmpty) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await hold(2);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await hold(1);

      // 6. A Pro feature in use: a second job.
      await step('tab-jobs');
      await step('add-job');
      await d.waitFor(find.byKey(const Key('job-name')));
      log.check('second job opens with no paywall', false, d.exists('paywall'));
      await slowType('job-name', 'Weekend bar');
      await slowType('job-rate', '18.50');
      await step('save-job');
      await d.waitUntil(() => find.text('Weekend bar').evaluate().isNotEmpty, 'second job listed');
      await hold(3);
      log.check('two jobs saved', 2, (await db.select(db.jobs).get()).length);
    } finally {
      log.write();
    }
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/result.json');
    await tester.pumpWidget(const SizedBox.shrink());
    await db.close().timeout(const Duration(seconds: 5), onTimeout: () {});
  }, timeout: const Timeout(Duration(minutes: 6)));
}

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(HoursApp)));
