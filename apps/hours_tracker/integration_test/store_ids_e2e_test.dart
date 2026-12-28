// End-to-end through the real store code (IapStoreGateway and the
// in_app_purchase plugin), with only the platform under the plugin faked:
// Wagebird sells Pro as wagebird_pro_annual, because Apple wants product ids
// unique across the whole developer account, while the rest of the app
// calls it pro_annual.
//
// What could go wrong, written down before the code:
//   1. The store is asked for pro_annual instead of wagebird_pro_annual, so
//      the paywall says the store can't be reached and nothing can be bought.
//   2. The purchase comes back as wagebird_pro_annual and is not taken for
//      Pro: the person pays and nothing unlocks.
//   3. A purchase of some other product (another app's pro_annual, a stale
//      one) unlocks Pro.
//   4. A purchase is never completed, so Play refunds it after three days.
//   5. A reinstall restores wagebird_pro_annual but Pro stays off.
//   6. Settings' manage link names the wrong subscription on Play.
//
// Run: flutter test integration_test/store_ids_e2e_test.dart -d <device>
import 'dart:async';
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
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const artifactRoot = String.fromEnvironment('ARTIFACT_DIR', defaultValue: 'test-artifacts/manual-store-ids');

/// The store as the plugin sees it: knows only wagebird_pro_annual.
class FakeIapPlatform extends InAppPurchasePlatform {
  final _stream = StreamController<List<PurchaseDetails>>.broadcast();
  final queried = <Set<String>>[];
  final bought = <String>[];
  final completed = <String>[];
  bool subscribed = false;

  PurchaseDetails _purchase(String id, PurchaseStatus status) => PurchaseDetails(
    purchaseID: 'GPA.${bought.length}',
    productID: id,
    verificationData: PurchaseVerificationData(localVerificationData: '', serverVerificationData: '', source: 'fake'),
    transactionDate: '0',
    status: status,
  )..pendingCompletePurchase = true;

  void deliver(String id, PurchaseStatus status) => _stream.add([_purchase(id, status)]);

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _stream.stream;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<ProductDetailsResponse> queryProductDetails(Set<String> identifiers) async {
    queried.add(identifiers);
    return ProductDetailsResponse(
      productDetails: [
        if (identifiers.contains('wagebird_pro_annual'))
          ProductDetails(
            id: 'wagebird_pro_annual',
            title: 'Wagebird Pro',
            description: 'Timesheet export, more jobs and no ads.',
            price: r'$9.99',
            rawPrice: 9.99,
            currencyCode: 'USD',
          ),
      ],
      notFoundIDs: [for (final i in identifiers) if (i != 'wagebird_pro_annual') i],
    );
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    final id = purchaseParam.productDetails.id;
    bought.add(id);
    subscribed = true;
    scheduleMicrotask(() => deliver(id, PurchaseStatus.purchased));
    return true;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async => completed.add(purchase.productID);

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    if (subscribed) scheduleMicrotask(() => deliver('wagebird_pro_annual', PurchaseStatus.restored));
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Wagebird sells Pro under its own store id', (tester) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    Motion.ambient = false;
    addTearDown(() => Motion.ambient = true);
    final semantics = tester.ensureSemantics();
    final log = E2eLog('hours_tracker: Pro under its own store id', artifactRoot);
    // On a phone, the first use of the plugin registers the real store;
    // take that first, then put the fake in its place.
    InAppPurchase.instance;
    final platform = FakeIapPlatform();
    InAppPurchasePlatform.instance = platform;
    final tmp = await Directory.systemTemp.createTemp('hours_tracker_store_ids');
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    final db = HoursDb(NativeDatabase(File('${tmp.path}/app.sqlite')));
    final links = RecordingLinkOpener();
    final d = E2eDriver(tester);

    // Nothing about the store is overridden: the shipped gateway and
    // entitlement service run, with the app's own config.
    Widget app() => ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        appConfigProvider.overrideWithValue(hoursConfig),
        hoursDbProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(TestClock(DateTime(2026, 11, 10, 8)).call),
        fileSharerProvider.overrideWithValue(RecordingFileSharer()),
        exportDirProvider.overrideWithValue(() async => tmp),
        reviewRequesterProvider.overrideWithValue(RecordingReviewRequester()),
        linkOpenerProvider.overrideWithValue(links),
      ],
      child: const HoursApp(),
    );
    ProviderContainer container() => ProviderScope.containerOf(tester.element(find.byType(HoursApp)));
    bool isPro() => container().read(entitlementServiceProvider).isPro;

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    try {
      log.check('the config sells wagebird_pro_annual', 'wagebird_pro_annual', hoursConfig.storeProductId);
      for (var i = 0; i < 3; i++) {
        await d.tapKey('onboarding-next');
      }
      await d.tapKey('add-first-job');
      await d.type('job-name', 'Warehouse');
      await d.type('job-rate', '20.00');
      await d.tapKey('save-job');
      await d.waitFor(find.byKey(const Key('add-shift')));
      await d.skipTour();

      // 3. Another product's purchase arrives first: it is completed (so the
      // store stops re-sending it) but does not unlock Pro.
      platform.deliver('pro_annual', PurchaseStatus.purchased);
      await d.waitUntil(() => platform.completed.contains('pro_annual'), 'stray purchase completed');
      log.check("3. another product's purchase does not unlock Pro", false, isPro());

      // 1. The paywall asks the store for this app's own id.
      await d.tapKey('tab-jobs');
      await d.tapKey('add-job');
      await d.waitFor(find.byKey(const Key('offer-pro_annual')));
      log.check('1. the store was asked for wagebird_pro_annual only', true,
          platform.queried.isNotEmpty && platform.queried.every((q) => q.length == 1 && q.single == 'wagebird_pro_annual'));
      log.check('1. the paywall shows the store price', true,
          (await d.textOf('paywall-summary')).contains(r'$9.99 a year'));

      // 2 and 4. Buying unlocks Pro and completes the purchase.
      await d.tapKey('offer-pro_annual');
      await d.waitFor(find.byKey(const Key('job-name')));
      log.check('2. the store was asked to sell wagebird_pro_annual', ['wagebird_pro_annual'], platform.bought);
      log.check('2. Pro is on after the store says purchased', true, isPro());
      log.check('4. the purchase was completed with the store', true, platform.completed.contains('wagebird_pro_annual'));
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 6. Settings' manage link names this app's subscription.
      await d.tapKey('open-settings');
      await d.tapKey('settings-pro');
      final opened = links.opened.isEmpty ? '' : links.opened.last.toString();
      log.check('6. the manage link opens the store', true,
          opened.startsWith('https://apps.apple.com/') || opened.contains('sku=wagebird_pro_annual'));
      if (!Platform.isIOS && !Platform.isMacOS) {
        log.check('6. Play manage link names wagebird_pro_annual and the package', true,
            opened.contains('sku=wagebird_pro_annual') && opened.contains('package=com.studioswiddle.wagebird'));
      }
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 5. A reinstall: local state wiped, the store restores the purchase.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await prefs.remove('core.pro.active');
      await prefs.remove('core.pro.checkedAt');
      await tester.pumpWidget(app());
      await d.waitUntil(() => prefs.getInt('core.pro.checkedAt') != null, 'start-up store check');
      await tester.pumpAndSettle();
      log.check('5. after a reinstall the restored wagebird_pro_annual turns Pro on', true, isPro());
    } finally {
      log.write();
      semantics.dispose();
    }
    expect(log.failures, isEmpty, reason: 'see $artifactRoot/result.json');
    await tester.pumpWidget(const SizedBox.shrink());
    await db.close().timeout(const Duration(seconds: 5), onTimeout: () {});
  }, timeout: const Timeout(Duration(minutes: 5)));
}
