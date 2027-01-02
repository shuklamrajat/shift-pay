// The walkthrough recorded for Apple App Review (Guideline 2.1): a first-time
// user opens Tipwell, sets up a serving job with a tip-out, logs two shifts
// with cash and card tips, reads the stats, buys Pro and uses a Pro feature. tool/record_review.sh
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
import 'package:tip_tracker/src/app.dart';
import 'package:tip_tracker/src/data/repository.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-walkthrough');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Tipwell walkthrough for App Review', (tester) async {
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final log = E2eLog('tip_tracker: App Review walkthrough', artifactRoot);
    final tmp = await Directory.systemTemp.createTemp('tip_tracker_walkthrough');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = TipsDb(NativeDatabase(File('${tmp.path}/tips.sqlite')));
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
        appConfigProvider.overrideWithValue(tipsConfig),
        tipsDbProvider.overrideWithValue(db),
        exportDirProvider.overrideWithValue(() async => tmp),
        reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
        linkOpenerProvider.overrideWithValue(RecordingLinkOpener()),
        storeGatewayProvider.overrideWithValue(store),
      ],
      child: const TipApp(),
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

      // 2. Set up the first job: a server with a 3% of sales tip-out.
      await d.waitFor(find.byKey(const Key('job-name')));
      await step('role-server');
      await slowType('job-name', 'Luna Bistro');
      await slowType('job-wage', '2.13');
      await d.tap(find.descendant(of: find.byKey(const Key('tipout-kind')), matching: find.text('% sales')));
      await slowType('tipout-value', '3');
      await hold(1.2);
      await step('job-save');
      await d.waitFor(find.byKey(const Key('empty-add-shift')));
      await hold(1.2);
      await d.skipTour();

      // 3. Log today's lunch and dinner shifts.
      Future<void> shift(String start, String end, String brk, String cash, String card, String sales) async {
        await step(d.exists('empty-add-shift') ? 'empty-add-shift' : 'add-shift');
        await slowType('shift-start', start);
        await slowType('shift-end', end);
        await slowType('shift-break', brk);
        await slowType('shift-cash', cash);
        await slowType('shift-card', card);
        await slowType('shift-sales', sales);
        await hold(2);
        await step('shift-save');
        await d.waitUntil(() => find.byKey(const Key('shift-form')).evaluate().isEmpty, 'shift saved');
        await hold(1.5);
      }

      await shift('11:00', '15:00', '0', '38', '64.50', '610');
      await shift('17:00', '23:00', '30', '82', '141.50', '1240');
      log.check('two shifts saved', 2, (await db.select(db.shifts).get()).length);
      await hold(2);

      // 4. Stats for the week.
      await step('tab-stats');
      await hold(3);

      // 5. Pro: the paywall with the price and terms, then buying it.
      await step('tab-settings');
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

      // 6. A Pro feature in use: a second job.
      await step('tab-jobs');
      await step('add-job');
      await d.waitFor(find.byKey(const Key('job-name')));
      log.check('second job opens with no paywall', false, d.exists('paywall'));
      await step('role-bartender');
      await slowType('job-name', 'Dock Bar');
      await slowType('job-wage', '5');
      await step('job-save');
      await d.waitUntil(() => find.text('Dock Bar').evaluate().isNotEmpty, 'second job listed');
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

ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(TipApp)));
