#!/usr/bin/env python3
"""Set up the Pro subscription (pro_annual, $9.99 a year, 7-day free trial)
in App Store Connect and Google Play for one app.

  store_products.py apple BUNDLE_ID APP_NAME OUT_DIR [--apply]
  store_products.py play  PACKAGE   APP_NAME OUT_DIR [--apply] [--activate]

The product id is the app's own (AppConfig.storeProductId: pro_annual for
Tipwell, <app>_pro_annual for the rest), because Apple wants product ids
unique across the whole developer account.

Without --apply it only reads and writes OUT_DIR/<store>-plan.json: what
exists now, the price it would set in each country, and anything that blocks
it. With --apply it creates what is missing and leaves what exists alone, so
a run that stopped halfway can simply be run again. It never submits
anything for review: Apple reviews the subscription with the next app
version, and Play's base plan and offer are created inactive unless
--activate is given too.

What could go wrong, written down before the code:
  1. The product id differs from the app's: the paywall finds nothing. The
     id is read from the app's own config, never typed here.
  2. An older Pro (e.g. $19.99) already exists: the plan lists it and apply
     refuses to make a second subscription next to it.
  3. Apple has no $9.99 price point in the US: the plan fails loudly.
  4. Other countries get odd prices: Apple's own equalized prices and Play's
     own converted prices are used, never ours.
  5. The trial is missing in some countries: the plan counts countries with a
     price and countries with the trial; they must match.
  6. Play refuses subscriptions until a build that uses billing is uploaded:
     reported as a blocker, not an error.
  7. The upload robot has no access to an app: reported per app.
  8. A run stops halfway: every step looks before it creates.

Apple needs KEY_PATH, KEY_ID, ISSUER_ID; Play needs PLAY_SERVICE_ACCOUNT_JSON.
"""
import json
import os
import re
import sys

APP_DIRS = {'Wagebird': 'apps/hours_tracker', 'Tipwell': 'apps/tip_tracker',
            'Wrenchnote': 'apps/fuel_log', 'Housetally': 'apps/home_inventory'}
REPOS = {'Wagebird': 'shift-pay', 'Tipwell': 'shift-pay', 'Wrenchnote': 'fuel-service-log',
         'Housetally': 'home-inventory'}
PRODUCT_ID = None  # set in main() from the app's config
BASE_PLAN = 'yearly'
TRIAL_OFFER = 'free-trial-7d'
USD = '9.99'
HERE = os.path.dirname(os.path.abspath(__file__))


def product_id(name, config_text):
    m = re.search(r"storeProductId: '([^']+)'", config_text)
    if not m:
        raise SystemExit(f'{name} has no storeProductId in its app.dart')
    return m.group(1)


def description(name):
    return {
        'Wagebird': 'Timesheet export, more jobs and no ads.',
        'Tipwell': 'PDF and CSV exports, more jobs and no ads.',
        'Wrenchnote': 'More vehicles, exports and no ads.',
        'Housetally': 'Unlimited items, the insurance export and no ads.',
    }[name]


# --------------------------------------------------------------- Apple ----
def apple(bundle, name, out, apply):
    sys.path.insert(0, HERE)
    from asc_signing import call  # noqa: E402

    def all_pages(path):
        data, nxt = [], path
        while nxt:
            r = call('GET', nxt)
            data += r.get('data', [])
            link = (r.get('links') or {}).get('next')
            nxt = link.split('/v1', 1)[1] if link else None
        return data

    plan = {'store': 'apple', 'bundle': bundle, 'product': PRODUCT_ID, 'blockers': [], 'actions': []}
    apps = call('GET', f'/apps?filter[bundleId]={bundle}')['data']
    if not apps:
        raise SystemExit(f'No app with bundle id {bundle}')
    app_id = apps[0]['id']
    plan['app_id'] = app_id

    groups = all_pages(f'/apps/{app_id}/subscriptionGroups?limit=50')
    plan['existing_groups'] = [g['attributes']['referenceName'] for g in groups]
    subs = []
    for g in groups:
        for s in all_pages(f"/subscriptionGroups/{g['id']}/subscriptions?limit=50"):
            subs.append((g, s))
    plan['existing_subscriptions'] = [
        {'productId': s['attributes']['productId'], 'state': s['attributes'].get('state'),
         'period': s['attributes'].get('subscriptionPeriod')} for _, s in subs]
    others = [s for _, s in subs if s['attributes']['productId'] != PRODUCT_ID]
    if others:
        plan['blockers'].append('Other subscriptions already exist: '
                                + ', '.join(s['attributes']['productId'] for s in others))
    in_app = all_pages(f'/apps/{app_id}/inAppPurchasesV2?limit=50')
    plan['existing_in_app_purchases'] = [p['attributes'].get('productId') for p in in_app]

    mine = [(g, s) for g, s in subs if s['attributes']['productId'] == PRODUCT_ID]
    group = mine[0][0] if mine else (groups[0] if groups else None)
    sub = mine[0][1] if mine else None

    if apply and not plan['blockers']:
        if not group:
            group = call('POST', '/subscriptionGroups', {'data': {
                'type': 'subscriptionGroups', 'attributes': {'referenceName': f'{name} Pro'},
                'relationships': {'app': {'data': {'type': 'apps', 'id': app_id}}}}})['data']
            call('POST', '/subscriptionGroupLocalizations', {'data': {
                'type': 'subscriptionGroupLocalizations', 'attributes': {'name': f'{name} Pro', 'locale': 'en-US'},
                'relationships': {'subscriptionGroup': {'data': {'type': 'subscriptionGroups', 'id': group['id']}}}}})
            plan['actions'].append('created subscription group')
        if not sub:
            sub = call('POST', '/subscriptions', {'data': {
                'type': 'subscriptions',
                'attributes': {'name': f'{name} Pro yearly', 'productId': PRODUCT_ID,
                               'subscriptionPeriod': 'ONE_YEAR', 'familySharable': False, 'groupLevel': 1,
                               'reviewNote': (f'{name} Pro unlocks: {description(name)} Open Settings, then the '
                                              f'Pro row, to see the paywall. No sign-in is needed.')},
                'relationships': {'group': {'data': {'type': 'subscriptionGroups', 'id': group['id']}}}}})['data']
            call('POST', '/subscriptionLocalizations', {'data': {
                'type': 'subscriptionLocalizations',
                'attributes': {'name': f'{name} Pro', 'locale': 'en-US', 'description': description(name)},
                'relationships': {'subscription': {'data': {'type': 'subscriptions', 'id': sub['id']}}}}})
            plan['actions'].append('created subscription pro_annual')

    # Price: the US $9.99 point and Apple's own equalized prices elsewhere.
    sub_id = sub['id'] if sub else None
    if sub_id:
        points = all_pages(f'/subscriptions/{sub_id}/pricePoints?filter[territory]=USA&limit=200')
        usd = [p for p in points if p['attributes']['customerPrice'] == USD]
        if not usd:
            raise SystemExit(f'Apple has no {USD} US price point for this subscription')
        eq = all_pages(f"/subscriptionPricePoints/{usd[0]['id']}/equalizations?limit=200&include=territory")
        prices = {'USA': USD}
        for p in eq:
            terr = p['relationships']['territory']['data']['id']
            prices[terr] = p['attributes']['customerPrice']
        plan['prices'] = prices
        have_prices = {pr['relationships']['territory']['data']['id'] for pr in
                       all_pages(f'/subscriptions/{sub_id}/prices?include=territory&limit=200')}
        have_trial = {o['relationships']['territory']['data']['id'] for o in
                      all_pages(f'/subscriptions/{sub_id}/introductoryOffers?include=territory&limit=200')}
        plan['countries_priced_now'], plan['countries_with_trial_now'] = len(have_prices), len(have_trial)
        if apply and not plan['blockers']:
            has_avail = bool(call('GET', f'/subscriptions/{sub_id}/subscriptionAvailability', ok=(200, 404)).get('data'))
            if not has_avail:
                terrs = sorted(set(prices) - {'CHN'})  # the app itself is not sold in China mainland
                call('POST', '/subscriptionAvailabilities', {'data': {
                    'type': 'subscriptionAvailabilities', 'attributes': {'availableInNewTerritories': True},
                    'relationships': {
                        'subscription': {'data': {'type': 'subscriptions', 'id': sub_id}},
                        'availableTerritories': {'data': [{'type': 'territories', 'id': t} for t in terrs]}}}})
                plan['actions'].append(f'made it available in {len(terrs)} countries')
            for terr, point in [('USA', usd[0])] + [(p['relationships']['territory']['data']['id'], p) for p in eq]:
                # China mainland gets a price too, though the app isn't sold
                # there: App Store Connect won't add a subscription for review
                # while any territory lacks one.
                if terr not in have_prices:
                    call('POST', '/subscriptionPrices', {'data': {
                        'type': 'subscriptionPrices', 'attributes': {'preserveCurrentPrice': False},
                        'relationships': {
                            'subscription': {'data': {'type': 'subscriptions', 'id': sub_id}},
                            'subscriptionPricePoint': {'data': {'type': 'subscriptionPricePoints', 'id': point['id']}},
                            'territory': {'data': {'type': 'territories', 'id': terr}}}}})
                if terr not in have_trial:
                    call('POST', '/subscriptionIntroductoryOffers', {'data': {
                        'type': 'subscriptionIntroductoryOffers',
                        'attributes': {'duration': 'ONE_WEEK', 'offerMode': 'FREE_TRIAL', 'numberOfPeriods': 1},
                        'relationships': {
                            'subscription': {'data': {'type': 'subscriptions', 'id': sub_id}},
                            'territory': {'data': {'type': 'territories', 'id': terr}}}}})
            plan['actions'].append(f'priced and trialled in {len(prices)} countries')
            have_prices = {pr['relationships']['territory']['data']['id'] for pr in
                           all_pages(f'/subscriptions/{sub_id}/prices?include=territory&limit=200')}
            have_trial = {o['relationships']['territory']['data']['id'] for o in
                          all_pages(f'/subscriptions/{sub_id}/introductoryOffers?include=territory&limit=200')}
            plan['countries_priced_now'], plan['countries_with_trial_now'] = len(have_prices), len(have_trial)
            review_screenshot(call, sub_id, name, plan)
            state = call('GET', f'/subscriptions/{sub_id}')['data']['attributes'].get('state')
            plan['apple_state_now'] = state
            if have_prices != have_trial:
                plan['blockers'].append('Trial missing in: ' + ', '.join(sorted(have_prices - have_trial)))
    else:
        # Read Apple's price points through any in-app item's price API is
        # not possible before the subscription exists; say what would happen.
        plan['prices'] = {'USA': USD, 'others': "Apple's equalized prices for the US $9.99 point"}
        plan['actions_on_apply'] = ['create group "%s Pro"' % name, 'create pro_annual ONE_YEAR',
                                    'price $9.99 + equalized', '7-day free trial in every priced country']
    return plan


def review_screenshot(call, sub_id, name, plan):
    """Apple needs one picture of the purchase screen to review the
    subscription. It comes from store/review-shots/<App>.png, rendered at
    iPhone size by the app's own end-to-end test."""
    import hashlib
    import requests
    path = os.path.join(HERE, '..', 'store', 'review-shots', f'{name}.png')
    have = call('GET', f'/subscriptions/{sub_id}/appStoreReviewScreenshot', ok=(200, 404)).get('data')
    if have:
        plan['review_screenshot'] = 'already there'
        return
    if not os.path.exists(path):
        plan['blockers'].append(f'No review screenshot at store/review-shots/{name}.png')
        return
    data = open(path, 'rb').read()
    shot = call('POST', '/subscriptionAppStoreReviewScreenshots', {'data': {
        'type': 'subscriptionAppStoreReviewScreenshots',
        'attributes': {'fileName': f'{name.lower()}-pro-review.png', 'fileSize': len(data)},
        'relationships': {'subscription': {'data': {'type': 'subscriptions', 'id': sub_id}}}}})['data']
    for op in shot['attributes']['uploadOperations']:
        part = data[op['offset']:op['offset'] + op['length']]
        r = requests.request(op['method'], op['url'], data=part,
                             headers={h['name']: h['value'] for h in op['requestHeaders']}, timeout=120)
        if r.status_code >= 300:
            raise SystemExit(f'review screenshot upload failed: {r.status_code}')
    call('PATCH', f"/subscriptionAppStoreReviewScreenshots/{shot['id']}", {'data': {
        'type': 'subscriptionAppStoreReviewScreenshots', 'id': shot['id'],
        'attributes': {'uploaded': True, 'sourceFileChecksum': hashlib.md5(data).hexdigest()}}})
    plan['actions'].append('uploaded the review screenshot')


# ---------------------------------------------------------------- Play ----
def play(package, name, out, apply, activate):
    sys.path.insert(0, HERE)
    from play_upload import Play, credentials_from_env, PlayError  # noqa: E402
    plan = {'store': 'play', 'package': package, 'product': PRODUCT_ID, 'blockers': [], 'actions': []}
    try:
        p = Play(credentials_from_env(), package)
    except PlayError as e:
        plan['blockers'].append(str(e))
        return plan
    base = p.app
    try:
        subs = p.call('GET', f'{base}/subscriptions?pageSize=100', 'list subscriptions').get('subscriptions', [])
    except PlayError as e:
        plan['blockers'].append(f'Cannot read subscriptions: {e}')
        return plan
    plan['existing_subscriptions'] = [
        {'productId': s['productId'],
         'basePlans': [{'id': b['basePlanId'], 'state': b.get('state')} for b in s.get('basePlans', [])]}
        for s in subs]
    try:
        inapp = p.call('GET', f'{base}/inappproducts', 'list in-app products').get('inappproduct', [])
        plan['existing_in_app_products'] = [i.get('sku') for i in inapp]
    except PlayError as e:
        plan['existing_in_app_products'] = f'unreadable: {e}'
    others = [s['productId'] for s in subs if s['productId'] != PRODUCT_ID]
    if others:
        plan['blockers'].append('Other subscriptions already exist: ' + ', '.join(others))
    try:
        conv = p.call('POST', f'{base}/pricing:convertRegionPrices', 'convert $9.99',
                      json={'price': {'currencyCode': 'USD', 'units': '9', 'nanos': 990000000}})
    except PlayError as e:
        plan['blockers'].append(f'Cannot read Play prices: {e}')
        return plan
    regions = {}
    for code, v in conv.get('convertedRegionPrices', {}).items():
        pr = v['price']
        regions[code] = {'currencyCode': pr['currencyCode'], 'units': pr.get('units', '0'), 'nanos': pr.get('nanos', 0)}
    regions['US'] = {'currencyCode': 'USD', 'units': '9', 'nanos': 990000000}
    plan['prices'] = {c: f"{r['currencyCode']} {int(r['units']) + r['nanos'] / 1e9:.2f}" for c, r in sorted(regions.items())}
    version = conv.get('regionVersion', {}).get('version', '2022/02')
    mine = [s for s in subs if s['productId'] == PRODUCT_ID]
    if apply and not plan['blockers']:
        rc = [{'regionCode': c, 'price': r, 'newSubscriberAvailability': True} for c, r in regions.items()]
        if not mine:
            body = {'packageName': package, 'productId': PRODUCT_ID,
                    'listings': [{'languageCode': 'en-US', 'title': f'{name} Pro', 'description': description(name)}],
                    'basePlans': [{'basePlanId': BASE_PLAN,
                                   'autoRenewingBasePlanType': {'billingPeriodDuration': 'P1Y',
                                                                'resubscribeState': 'RESUBSCRIBE_STATE_ACTIVE',
                                                                'prorationMode': 'SUBSCRIPTION_PRORATION_MODE_CHARGE_ON_NEXT_BILLING_DATE'},
                                   'regionalConfigs': rc}]}
            try:
                p.call('POST', f'{base}/subscriptions?productId={PRODUCT_ID}&regionsVersion.version={version}',
                       'create pro_annual', json=body)
                plan['actions'].append('created subscription pro_annual with base plan yearly')
            except PlayError as e:
                plan['blockers'].append(f'Play refused the subscription: {e}')
                return plan
        offers = p.call('GET', f'{base}/subscriptions/{PRODUCT_ID}/basePlans/{BASE_PLAN}/offers',
                        'list offers').get('subscriptionOffers', [])
        if not any(o['offerId'] == TRIAL_OFFER for o in offers):
            body = {'packageName': package, 'productId': PRODUCT_ID, 'basePlanId': BASE_PLAN, 'offerId': TRIAL_OFFER,
                    'phases': [{'duration': 'P1W', 'recurrenceCount': 1,
                                'regionalConfigs': [{'regionCode': c, 'free': {}} for c in regions]}],
                    'targeting': {'acquisitionRule': {'scope': {'thisSubscription': {}}}},
                    'regionalConfigs': [{'regionCode': c, 'newSubscriberAvailability': True} for c in regions]}
            p.call('POST', f'{base}/subscriptions/{PRODUCT_ID}/basePlans/{BASE_PLAN}/offers'
                           f'?offerId={TRIAL_OFFER}&regionsVersion.version={version}', 'create the trial', json=body)
            plan['actions'].append('created the 7-day free trial offer')
        if activate:
            p.call('POST', f'{base}/subscriptions/{PRODUCT_ID}/basePlans/{BASE_PLAN}:activate', 'activate base plan', json={})
            p.call('POST', f'{base}/subscriptions/{PRODUCT_ID}/basePlans/{BASE_PLAN}/offers/{TRIAL_OFFER}:activate',
                   'activate trial', json={})
            plan['actions'].append('activated the base plan and the trial')
    return plan


def main():
    global PRODUCT_ID
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    store, ident, name, out, config = args
    apply, activate = '--apply' in sys.argv, '--activate' in sys.argv
    PRODUCT_ID = product_id(name, open(config).read())
    os.makedirs(out, exist_ok=True)
    plan = apple(ident, name, out, apply) if store == 'apple' else play(ident, name, out, apply, activate)
    plan['mode'] = 'apply' if apply else 'plan'
    path = os.path.join(out, f'{store}-{name.lower()}-plan.json')
    json.dump(plan, open(path, 'w'), indent=1, sort_keys=True)
    print(json.dumps({k: v for k, v in plan.items() if k != 'prices'}, indent=1))
    print(f"{len(plan.get('prices', {}))} countries priced; written to {path}")
    if plan['blockers']:
        print('BLOCKERS:\n- ' + '\n- '.join(plan['blockers']))


if __name__ == '__main__':
    main()
