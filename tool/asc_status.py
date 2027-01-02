"""Read-only: print each app's App Store review state.

For every bundle id given, prints the newest iOS version's state, the newest
review submissions, and each subscription's state. Only GET requests; it
changes nothing at Apple. Needs KEY_PATH, KEY_ID, ISSUER_ID.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
from asc_signing import call  # noqa: E402


def main(bundles):
    for bundle in bundles:
        apps = call("GET", f"/apps?filter[bundleId]={bundle}")["data"]
        if not apps:
            print(f"{bundle}: no app"); continue
        app = apps[0]["id"]
        name = apps[0]["attributes"]["name"]
        v = call("GET", f"/apps/{app}/appStoreVersions?filter[platform]=IOS&limit=3")["data"]
        vers = ", ".join(f'{x["attributes"]["versionString"]}={x["attributes"].get("appVersionState") or x["attributes"].get("appStoreState")}' for x in v)
        s = call("GET", f"/reviewSubmissions?filter[app]={app}&filter[platform]=IOS&limit=5")["data"]
        subs = ", ".join(f'{x["attributes"].get("submittedDate","-")[:16]}={x["attributes"]["state"]}' for x in s)
        g = call("GET", f"/apps/{app}/subscriptionGroups?include=subscriptions")
        prods = ", ".join(f'{x["attributes"]["productId"]}={x["attributes"]["state"]}' for x in g.get("included", []) if x["type"] == "subscriptions")
        print(f"STATUS {name} | versions: {vers} | submissions: {subs} | subscriptions: {prods}")
        b = call("GET", f"/builds?filter[app]={app}&sort=-uploadedDate&limit=4&fields[builds]=version,uploadedDate,processingState,expired")["data"]
        print(f"BUILDS {name} | " + ", ".join(f'{x["attributes"]["version"]}@{x["attributes"]["uploadedDate"][:16]}={x["attributes"]["processingState"]}{" expired" if x["attributes"].get("expired") else ""}' for x in b))
    c = call("GET", "/certificates?limit=50&fields[certificates]=name,certificateType,displayName,expirationDate")["data"]
    for x in c:
        a = x["attributes"]
        print(f'CERT {a.get("certificateType")} | {a.get("displayName") or a.get("name")} | expires {str(a.get("expirationDate"))[:10]}')


if __name__ == "__main__":
    main(sys.argv[1:])
