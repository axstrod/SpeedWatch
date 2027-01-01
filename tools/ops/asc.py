#!/usr/bin/env python3
"""App Store Connect chores for CurveCrew.

  asc.py status                       read only: version, build, products, prices, pictures
  asc.py crashes                      read only: TestFlight crash reports with their logs
  asc.py new-version <1.2>            start the next version, on sale as soon as Apple approves it; sends nothing
  asc.py select-build <build number>  put a processed build on the version being prepared
  asc.py listing <listing.json>       fill in the page's text, categories and age answers
  asc.py free-download                make the app free to download; product prices don't change
  asc.py associated-domains           let curvecrew.com links open the app (turns on one App ID capability)
  asc.py lifetime-codes               two free Lifetime codes for John, one use each; shows them if they exist
  asc.py year-code                    one free year code for one person, ends without charging; shows it if it exists
  asc.py month-code, month-code-off   the same, for a free month
  asc.py year-code-off                expire the unused codes of that batch; redeemed ones stay valid
  asc.py lifetime-codes-off           expire the unused codes of that batch; redeemed ones stay valid
  asc.py us-only                      sell the app and its products in the United States only
  asc.py manual-release               make the version wait for a person after approval
  asc.py auto-release                 put the version on sale as soon as Apple approves it
  asc.py review-draft                 put the version, plan group and products in one draft; sends nothing
  asc.py review-submit <build number> SENDS that draft to Apple. Only after John's yes to this submission
  asc.py screenshots <folder>         replace the large-iPhone pictures with the folder's PNGs

Needs ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8. There is deliberately no command that
changes a product's price. Submitting needs John's yes each time: with automatic release,
the app goes on sale as soon as Apple approves it.
"""
import base64, hashlib, json, os, sys, time, urllib.error, urllib.parse, urllib.request

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

API = "https://api.appstoreconnect.apple.com"
BUNDLE = "com.axstrod.CurveCrew"
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}


class ApiError(Exception):
    pass


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()


def token():
    key = serialization.load_pem_private_key(os.environ["ASC_KEY_P8"].strip().encode() + b"\n", None)
    now = int(time.time())
    head = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"].strip(), "typ": "JWT"}
    body = {"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"}
    signing = b64(json.dumps(head).encode()) + "." + b64(json.dumps(body).encode())
    r, s = decode_dss_signature(key.sign(signing.encode(), ec.ECDSA(hashes.SHA256())))
    return signing + "." + b64(r.to_bytes(32, "big") + s.to_bytes(32, "big"))


def call(method, path, body=None, **query):
    url = path if path.startswith("https://") else API + path
    if query:
        url += "?" + urllib.parse.urlencode({k.replace("__", "[") + ("]" if "__" in k else ""): v for k, v in query.items()})
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("Authorization", "Bearer " + token())
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise ApiError(f"{method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:1500]}") from None


def get(path, **query):
    return call("GET", path, **query)


def attempt(label, fn):
    """One missing permission or empty record must not hide the rest of the report."""
    try:
        return fn()
    except ApiError as e:
        print(f"  {label}: could not read ({str(e)[:400]})")


def app_id():
    apps = get("/v1/apps", filter__bundleId=BUNDLE)["data"]
    if not apps:
        raise ApiError("no app with bundle id " + BUNDLE)
    return apps[0]["id"]


def versions(app):
    return get(f"/v1/apps/{app}/appStoreVersions", include="build", limit=10)


def editable_version(app):
    for v in versions(app)["data"]:
        if v["attributes"]["appVersionState"] in EDITABLE:
            return v
    raise ApiError("no version is open for editing")


def localizations(version):
    return get(f"/v1/appStoreVersions/{version}/appStoreVersionLocalizations")["data"]


def screenshot_sets(localization):
    return get(f"/v1/appStoreVersionLocalizations/{localization}/appScreenshotSets", include="appScreenshots", limit=50)


def show_version(v, builds):
    a = v["attributes"]
    build = (v["relationships"].get("build") or {}).get("data")
    print(f"VERSION {a['versionString']}: {a['appVersionState']}, release type {a['releaseType']}, "
          f"build {builds.get(build['id'], build['id']) if build else 'none selected'}")
    print("  copyright", "filled in" if a.get("copyright") else "EMPTY")
    for loc in localizations(v["id"]):
        t = loc["attributes"]
        filled = [k for k in ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl") if t.get(k)]
        print(f"  {t['locale']}: filled in: {', '.join(filled) or 'nothing'}; support {t.get('supportUrl')}")
        sets = screenshot_sets(loc["id"])
        shots = {i["id"]: i["attributes"] for i in sets.get("included", [])}
        if not sets["data"]:
            print("    no screenshots")
        for s in sets["data"]:
            print("    " + s["attributes"]["screenshotDisplayType"])
            for ref in s["relationships"]["appScreenshots"].get("data", []):
                p = shots[ref["id"]]
                print(f"      {p['fileName']} ({(p.get('assetDeliveryState') or {}).get('state')})")
    review = attempt("review details", lambda: get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail"))
    if review and review.get("data"):
        r = review["data"]["attributes"]
        contact = all(r.get(k) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"))
        print(f"  review details: contact complete {contact}, sign-in required {r.get('demoAccountRequired')}, "
              f"notes {len(r.get('notes') or '')} characters")


def price_usa_subscription(sid):
    r = get(f"/v1/subscriptions/{sid}/prices", filter__territory="USA", include="subscriptionPricePoint", limit=50)
    points = {i["id"]: i["attributes"]["customerPrice"] for i in r.get("included", []) if i["type"] == "subscriptionPricePoints"}
    out = []
    for p in r["data"]:
        ref = p["relationships"]["subscriptionPricePoint"]["data"]["id"]
        out.append(f"${points.get(ref)} (from {p['attributes'].get('startDate') or 'the start'})")
    return ", ".join(out) or "no US price"


def price_usa_iap(iid):
    schedule = get(f"/v2/inAppPurchases/{iid}/iapPriceSchedule")["data"]["id"]
    r = get(f"/v1/inAppPurchasePriceSchedules/{schedule}/manualPrices", filter__territory="USA",
            include="inAppPurchasePricePoint", limit=50)
    return ", ".join("$" + i["attributes"]["customerPrice"] for i in r.get("included", [])
                     if i["type"] == "inAppPurchasePricePoints") or "no US price"


def product_text(path):
    """Which languages have a name and a description."""
    found = get(path)["data"]
    return ", ".join(f"{x['attributes']['locale']} name {'yes' if x['attributes'].get('name') else 'NO'}"
                     + (f", description {'yes' if x['attributes'].get('description') else 'NO'}" if "description" in x["attributes"] else "")
                     for x in found) or "MISSING"


def review_picture(path):
    try:
        d = get(path).get("data")
    except ApiError as e:
        if "HTTP 404" in str(e):
            return "missing"
        raise
    return ((d["attributes"].get("assetDeliveryState") or {}).get("state") or "present") if d else "missing"


def status():
    app = app_id()
    info = get(f"/v1/apps/{app}")["data"]["attributes"]
    print(f"APP {info['name']} ({info['bundleId']}), Apple id {app}")

    builds = get("/v1/builds", filter__app=app, sort="-uploadedDate", limit=10)["data"]
    names = {b["id"]: b["attributes"]["version"] for b in builds}
    vs = versions(app)
    names.update({i["id"]: i["attributes"]["version"] for i in vs.get("included", []) if i["type"] == "builds"})
    for v in vs["data"]:
        attempt("version", lambda v=v: show_version(v, names))
    print("BUILDS")
    for b in builds:
        a = b["attributes"]
        print(f"  {a['version']}: {a['processingState']}, uploaded {a['uploadedDate']}, expired {a['expired']}, "
              f"non-exempt encryption {a['usesNonExemptEncryption']}")

    def uploads():
        # An upload Apple refused while processing never appears under BUILDS; the reason is only here.
        ups = get(f"/v1/apps/{app}/buildUploads", limit=50)["data"]
        ups.sort(key=lambda u: u["attributes"].get("createdDate") or u["attributes"].get("uploadedDate") or "", reverse=True)
        print("NEWEST UPLOADS")
        for u in ups[:4]:
            a = u["attributes"]
            st = a.get("state") or {}
            print(f"  {a.get('cfBundleShortVersionString')} ({a.get('cfBundleVersion')}): {st.get('state')}, "
                  f"{a.get('uploadedDate') or a.get('createdDate')}")
            for kind in ("errors", "warnings", "infos"):
                for x in st.get(kind) or []:
                    print(f"    {kind}: {x.get('code')} {x.get('description')}")

    attempt("uploads", uploads)

    def subs():
        print("SUBSCRIPTIONS")
        for g in get(f"/v1/apps/{app}/subscriptionGroups", limit=20)["data"]:
            print(f"  group {g['attributes']['referenceName']}")
            attempt("group text", lambda: print("    shown to people:", product_text(
                f"/v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations")))
            for s in get(f"/v1/subscriptionGroups/{g['id']}/subscriptions", limit=50)["data"]:
                a = s["attributes"]
                print(f"    {a['productId']}: {a['state']}, {a['subscriptionPeriod']}, level {a['groupLevel']}")
                attempt("price", lambda: print("      US price", price_usa_subscription(s["id"])))
                attempt("text", lambda: print("      text", product_text(f"/v1/subscriptions/{s['id']}/subscriptionLocalizations")))
                attempt("picture", lambda: print("      review picture",
                        review_picture(f"/v1/subscriptions/{s['id']}/appStoreReviewScreenshot")))
    attempt("subscriptions", subs)

    def iaps():
        print("ONE-TIME PURCHASES")
        for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"]:
            a = i["attributes"]
            print(f"    {a['productId']}: {a['state']}, {a['inAppPurchaseType']}")
            attempt("price", lambda: print("      US price", price_usa_iap(i["id"])))
            attempt("text", lambda: print("      text", product_text(f"/v2/inAppPurchases/{i['id']}/inAppPurchaseLocalizations")))
            attempt("picture", lambda: print("      review picture",
                    review_picture(f"/v2/inAppPurchases/{i['id']}/appStoreReviewScreenshot")))
    attempt("one-time purchases", iaps)

    def subm():
        print("REVIEW SUBMISSIONS")
        for r in get(f"/v1/apps/{app}/reviewSubmissions", limit=10)["data"]:
            print(f"  {r['attributes']['state']}, submitted {r['attributes'].get('submittedDate')}")
    attempt("review submissions", subm)

    countries(app)

    def age():
        for i in get(f"/v1/apps/{app}/appInfos")["data"]:
            print(f"APP INFO: {i['attributes'].get('state')}, age rating {i['attributes'].get('appStoreAgeRating')}")
    attempt("app info", age)
    print("Apple's API doesn't show the Paid Apps agreement; readable prices don't prove it is active.")


def crashes():
    app = app_id()
    r = get(f"/v1/apps/{app}/betaFeedbackCrashSubmissions", sort="-createdDate", include="build", limit=20)
    builds = {i["id"]: i["attributes"]["version"] for i in r.get("included", []) if i["type"] == "builds"}
    print(len(r["data"]), "crash reports")
    for c in r["data"]:
        a = c["attributes"]
        build = (c["relationships"].get("build") or {}).get("data") or {}
        # The tester's email is in the answer; it is never printed.
        print(f"\n===== {a['createdDate']} build {builds.get(build.get('id'))} {a['deviceModel']} iOS {a['osVersion']}")
        print("comment:", a.get("comment"))
        log = attempt("log", lambda: get(f"/v1/betaFeedbackCrashSubmissions/{c['id']}/crashLog"))
        if log:
            print(log["data"]["attributes"]["logText"])


def new_version(number):
    app = app_id()
    old = versions(app)["data"]
    for v in old:
        a = v["attributes"]
        if a["versionString"] == number or a["appVersionState"] != "READY_FOR_DISTRIBUTION" and a["appVersionState"] != "REPLACED_WITH_NEW_VERSION":
            raise ApiError(f"version {a['versionString']} is already there: {a['appVersionState']}")
    copyright = next((v["attributes"]["copyright"] for v in old if v["attributes"].get("copyright")), None)
    made = call("POST", "/v1/appStoreVersions", {"data": {
        "type": "appStoreVersions",
        "attributes": {"platform": "IOS", "versionString": number, "releaseType": "AFTER_APPROVAL", "copyright": copyright},
        "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]["attributes"]
    print(f"Started version {made['versionString']}: {made['appVersionState']}, release type {made['releaseType']}")


def select_build(number):
    app = app_id()
    v = editable_version(app)
    found = get("/v1/builds", filter__app=app, filter__version=number)["data"]
    if len(found) != 1:
        raise ApiError(f"{len(found)} builds are numbered {number}")
    if found[0]["attributes"]["processingState"] != "VALID" or found[0]["attributes"]["expired"]:
        raise ApiError(f"build {number} isn't usable: {found[0]['attributes']['processingState']}")
    call("PATCH", f"/v1/appStoreVersions/{v['id']}/relationships/build", {"data": {"type": "builds", "id": found[0]["id"]}})
    now = get(f"/v1/appStoreVersions/{v['id']}/build")["data"]["attributes"]["version"]
    print(f"Version {v['attributes']['versionString']} now has build {now}")


def update(kind, ident, attributes=None, relationships=None):
    data = {"type": kind, "id": ident}
    if attributes:
        data["attributes"] = attributes
    if relationships:
        data["relationships"] = relationships
    return call("PATCH", f"/v1/{kind}/{ident}", {"data": data})


def listing(path):
    with open(path) as f:
        want = json.load(f)
    app = app_id()
    v = editable_version(app)
    problems = []

    def step(label, fn):
        try:
            fn()
            print("saved:", label)
        except ApiError as e:
            problems.append(label)
            print(f"NOT saved: {label}: {e}")

    [loc] = localizations(v["id"])
    text = ("description", "keywords", "promotionalText", "supportUrl", "marketingUrl") + (("whatsNew",) if "whatsNew" in want else ())
    step("version text", lambda: update("appStoreVersionLocalizations", loc["id"], {k: want[k] for k in text}))

    info = next(i for i in get(f"/v1/apps/{app}/appInfos")["data"] if i["attributes"]["state"] in EDITABLE)
    [info_loc] = get(f"/v1/appInfos/{info['id']}/appInfoLocalizations")["data"]
    step("name, subtitle, privacy address", lambda: update(
        "appInfoLocalizations", info_loc["id"], {k: want[k] for k in ("name", "subtitle", "privacyPolicyUrl")}))
    step("categories", lambda: update("appInfos", info["id"], relationships={
        k: {"data": {"type": "appCategories", "id": want[k]}} for k in ("primaryCategory", "secondaryCategory")}))
    age = get(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")["data"]["id"]
    step("age answers", lambda: update("ageRatingDeclarations", age, want["ageRating"]))
    step("content rights", lambda: update("apps", app, {"contentRightsDeclaration": want["contentRights"]}))

    def review():
        # The contact name and phone are John's to type in; they never pass through here.
        # Apple refuses to change saved notes until all four contact fields are filled in.
        fields = {"notes": want["reviewNotes"], "demoAccountRequired": False}
        try:
            old = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail").get("data")
        except ApiError as e:
            if "HTTP 404" not in str(e):
                raise
            old = None
        if old:
            update("appStoreReviewDetails", old["id"], fields)
        else:
            call("POST", "/v1/appStoreReviewDetails", {"data": {
                "type": "appStoreReviewDetails", "attributes": fields,
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": v["id"]}}}}})
    step("reviewer notes", review)
    live = get(f"/v1/appStoreVersionLocalizations/{loc['id']}")["data"]["attributes"]
    notes = get(f"/v1/appStoreVersions/{v['id']}/appStoreReviewDetail")["data"]["attributes"]["notes"]
    print("Read back:", ", ".join(f"{k} {'matches' if live[k] == want[k] else 'DIFFERS'}" for k in text),
          "reviewer notes", "match" if notes == want["reviewNotes"] else "DIFFER")
    now = get(f"/v1/appInfos/{info['id']}")["data"]["attributes"]
    print("Apple's age rating is now", now.get("appStoreAgeRating"))
    if problems:
        raise ApiError("not saved: " + ", ".join(problems))


def associated_domains():
    """Lets curvecrew.com links open the app. Only adds the capability; the app's
    entitlement and the site's apple-app-site-association file do the rest."""
    # The filter also matches longer ids, such as the widgets'.
    mine = [b for b in get("/v1/bundleIds", filter__identifier=BUNDLE, limit=50)["data"] if b["attributes"]["identifier"] == BUNDLE]
    if not mine:
        raise ApiError("no App ID " + BUNDLE)
    ids = [b["id"] for b in mine]
    print("the link file must name:", f"{mine[0]['attributes'].get('seedId')}.{BUNDLE}")

    def on():
        return "ASSOCIATED_DOMAINS" in [c["attributes"]["capabilityType"] for c in get(f"/v1/bundleIds/{ids[0]}/bundleIdCapabilities")["data"]]
    if on():
        return print("Associated Domains is already on")
    call("POST", "/v1/bundleIdCapabilities", {"data": {
        "type": "bundleIdCapabilities", "attributes": {"capabilityType": "ASSOCIATED_DOMAINS", "settings": []},
        "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": ids[0]}}}}})
    print("Associated Domains is", "on" if on() else "STILL OFF")


def lifetime_codes():
    """John asked for two on 2026-12-30. Apple makes at least 500 at a time, so this makes one
    batch and shows two. The product's price doesn't change."""
    app, name = app_id(), "Lifetime free, two single uses"
    [life] = [i for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"] if i["attributes"]["productId"].endswith(".lifetime")]
    offer = next((o for o in get(f"/v2/inAppPurchases/{life['id']}/offerCodes", limit=50)["data"] if o["attributes"]["name"] == name), None)
    if not offer:
        free = [p for p in get(f"/v2/inAppPurchases/{life['id']}/pricePoints", filter__territory="USA", limit=8000)["data"]
                if float(p["attributes"]["customerPrice"]) == 0]
        links = {"territory": {"data": {"type": "territories", "id": "USA"}}}
        if free:
            links["pricePoint"] = {"data": {"type": "inAppPurchasePricePoints", "id": free[0]["id"]}}
        print("free price point:", "found" if free else "none listed")
        offer = call("POST", "/v1/inAppPurchaseOfferCodes", {
            "data": {"type": "inAppPurchaseOfferCodes",
                     "attributes": {"name": name, "customerEligibilities": ["NON_SPENDER", "ACTIVE_SPENDER", "CHURNED_SPENDER"]},
                     "relationships": {"inAppPurchase": {"data": {"type": "inAppPurchases", "id": life["id"]}},
                                       "prices": {"data": [{"type": "inAppPurchaseOfferPrices", "id": "${usa}"}]}}},
            "included": [{"type": "inAppPurchaseOfferPrices", "id": "${usa}", "relationships": links}]})["data"]
    where = f"/v1/inAppPurchaseOfferCodes/{offer['id']}"
    print("offer settings:", json.dumps(get(where)["data"]["attributes"]))
    for p in get(where + "/prices", include="pricePoint,territory", limit=50).get("included", []):
        print("offer:", p["id"] if p["type"] == "territories" else "$" + p["attributes"]["customerPrice"])
    batches = get(where + "/oneTimeUseCodes")["data"]
    if not batches:
        batches = [call("POST", "/v1/inAppPurchaseOfferCodeOneTimeUseCodes", {"data": {
            "type": "inAppPurchaseOfferCodeOneTimeUseCodes",
            "attributes": {"numberOfCodes": 500, "expirationDate": "2027-01-31"},
            "relationships": {"offerCode": {"data": {"type": "inAppPurchaseOfferCodes", "id": offer["id"]}}}}})["data"]]
    [batch] = batches
    a = batch["attributes"]
    print("batch:", json.dumps(a))
    for _ in range(4):      # Apple takes a moment to make them
        req = urllib.request.Request(f"{API}/v1/inAppPurchaseOfferCodeOneTimeUseCodes/{batch['id']}/values")
        req.add_header("Authorization", "Bearer " + token())
        req.add_header("Accept", "text/csv")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                lines = [x for x in r.read().decode().splitlines() if x.strip()]
            if len(lines) >= 2:
                print(len(lines), "lines; the first two codes are John's:")
                return print("\n".join(lines[:3]))
        except urllib.error.HTTPError as e:
            print("not ready:", e.code, e.read().decode(errors="replace")[:300])
        time.sleep(10)
    raise ApiError("the codes aren't ready yet; run this again")


def plan_of(period):
    for g in get(f"/v1/apps/{app_id()}/subscriptionGroups", limit=20)["data"]:
        for x in get(f"/v1/subscriptionGroups/{g['id']}/subscriptions", limit=50)["data"]:
            if x["attributes"]["subscriptionPeriod"] == period:
                return x
    raise ApiError(f"no {period} plan")


YEAR_OFFER = "Free year, one person"
MONTH_OFFER = "Free month, one person"


def offer_named(plan, name):
    return next((o for o in get(f"/v1/subscriptions/{plan['id']}/offerCodes", limit=50)["data"] if o["attributes"]["name"] == name), None)


def year_code():
    """John asked for one on 2026-12-30: a free year for one person that ends without charging."""
    free_code("ONE_YEAR", YEAR_OFFER)


def month_code():
    """John asked for one on 2027-01-01: a free month for one person that ends without charging."""
    free_code("ONE_MONTH", MONTH_OFFER)


def free_code(period, name):
    """Apple makes at least 500 codes at a time, so this makes one batch and shows one."""
    plan = plan_of(period)
    print("plan:", plan["attributes"]["productId"], plan["attributes"]["state"])
    offer = offer_named(plan, name)
    if not offer:
        offer = call("POST", "/v1/subscriptionOfferCodes", {
            "data": {"type": "subscriptionOfferCodes",
                     "attributes": {"name": name, "customerEligibilities": ["NEW", "EXISTING", "EXPIRED"],
                                    "offerEligibility": "REPLACE_INTRO_OFFERS", "duration": period, "offerMode": "FREE_TRIAL",
                                    "numberOfPeriods": 1, "autoRenewEnabled": False},
                     "relationships": {"subscription": {"data": {"type": "subscriptions", "id": plan["id"]}},
                                       "prices": {"data": [{"type": "subscriptionOfferCodePrices", "id": "${usa}"}]}}},
            "included": [{"type": "subscriptionOfferCodePrices", "id": "${usa}",
                          "relationships": {"territory": {"data": {"type": "territories", "id": "USA"}}}}]})["data"]
    where = f"/v1/subscriptionOfferCodes/{offer['id']}"
    settings = get(where)["data"]["attributes"]
    print("offer settings:", json.dumps(settings))
    if settings.get("autoRenewEnabled") is not False or settings["offerMode"] != "FREE_TRIAL" or settings["duration"] != period:
        raise ApiError("the offer isn't a free plan that ends by itself; no code made")
    batches = get(where + "/oneTimeUseCodes")["data"]
    if not batches:
        batches = [call("POST", "/v1/subscriptionOfferCodeOneTimeUseCodes", {"data": {
            "type": "subscriptionOfferCodeOneTimeUseCodes",
            "attributes": {"numberOfCodes": 500, "expirationDate": "2027-01-31"},
            "relationships": {"offerCode": {"data": {"type": "subscriptionOfferCodes", "id": offer["id"]}}}}})["data"]]
    [batch] = batches
    print("batch:", json.dumps(batch["attributes"]))
    for _ in range(4):      # Apple takes a moment to make them
        req = urllib.request.Request(f"{API}/v1/subscriptionOfferCodeOneTimeUseCodes/{batch['id']}/values")
        req.add_header("Authorization", "Bearer " + token())
        req.add_header("Accept", "text/csv")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                lines = [x for x in r.read().decode().splitlines() if x.strip()]
            if lines:
                return print(f"{len(lines)} lines; the first code is John's:\n" + "\n".join(lines[:2]))
        except urllib.error.HTTPError as e:
            print("not ready:", e.code, e.read().decode(errors="replace")[:300])
        time.sleep(10)
    raise ApiError("the code isn't ready yet; run this again")


def year_code_off():
    free_code_off("ONE_YEAR", YEAR_OFFER)


def month_code_off():
    free_code_off("ONE_MONTH", MONTH_OFFER)


def free_code_off(period, name):
    """Expire the unused codes of that batch. Apple: people who already redeemed one aren't affected."""
    where = f"/v1/subscriptionOfferCodes/{offer_named(plan_of(period), name)['id']}/oneTimeUseCodes"
    [batch] = get(where)["data"]
    if batch["attributes"]["active"]:
        update("subscriptionOfferCodeOneTimeUseCodes", batch["id"], {"active": False})
    [batch] = get(where)["data"]
    print("batch now:", json.dumps(batch["attributes"]))
    if batch["attributes"]["active"]:
        raise ApiError("Apple still lists the batch as active")


def lifetime_codes_off():
    """Expire the unused codes of that batch. Apple: people who already redeemed one aren't affected."""
    app = app_id()
    [life] = [i for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"] if i["attributes"]["productId"].endswith(".lifetime")]
    [offer] = [o for o in get(f"/v2/inAppPurchases/{life['id']}/offerCodes", limit=50)["data"]
               if o["attributes"]["name"] == "Lifetime free, two single uses"]
    where = f"/v1/inAppPurchaseOfferCodes/{offer['id']}/oneTimeUseCodes"
    [batch] = get(where)["data"]
    if batch["attributes"]["active"]:
        update("inAppPurchaseOfferCodeOneTimeUseCodes", batch["id"], {"active": False})
    [batch] = get(where)["data"]
    print("batch now:", json.dumps(batch["attributes"]))
    if batch["attributes"]["active"]:
        raise ApiError("Apple still lists the batch as active")
    [life] = [i for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"] if i["id"] == life["id"]]
    print("Lifetime product:", life["attributes"]["state"])


def us_only():
    app = app_id()
    usa = {"type": "territories", "id": "USA"}
    try:
        current = get(f"/v1/apps/{app}/appAvailabilityV2").get("data")
    except ApiError as e:
        if "HTTP 404" not in str(e):
            raise
        current = None
    if current:
        raise ApiError("countries were already chosen; change them on Apple's website")
    everywhere = [t["id"] for t in get("/v1/territories", limit=200)["data"]]
    if "USA" not in everywhere:
        raise ApiError("Apple's country list has no USA")
    call("POST", "/v2/appAvailabilities", {
        "data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": False}, "relationships": {
            "app": {"data": {"type": "apps", "id": app}},
            "territoryAvailabilities": {"data": [
                {"type": "territoryAvailabilities", "id": "${%s}" % t} for t in everywhere]}}},
        "included": [{"type": "territoryAvailabilities", "id": "${%s}" % t, "attributes": {"available": t == "USA"},
                      "relationships": {"territory": {"data": {"type": "territories", "id": t}}}} for t in everywhere]})
    for g in get(f"/v1/apps/{app}/subscriptionGroups", limit=20)["data"]:
        for s in get(f"/v1/subscriptionGroups/{g['id']}/subscriptions", limit=50)["data"]:
            call("POST", "/v1/subscriptionAvailabilities", {"data": {
                "type": "subscriptionAvailabilities", "attributes": {"availableInNewTerritories": False},
                "relationships": {"subscription": {"data": {"type": "subscriptions", "id": s["id"]}},
                                  "availableTerritories": {"data": [usa]}}}})
    for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"]:
        call("POST", "/v1/inAppPurchaseAvailabilities", {"data": {
            "type": "inAppPurchaseAvailabilities", "attributes": {"availableInNewTerritories": False},
            "relationships": {"inAppPurchase": {"data": {"type": "inAppPurchases", "id": i["id"]}},
                              "availableTerritories": {"data": [usa]}}}})
    countries(app)


def free_download():
    app = app_id()
    points = get(f"/v1/apps/{app}/appPricePoints", filter__territory="USA", limit=200)["data"]
    [zero] = [p["id"] for p in points if float(p["attributes"]["customerPrice"]) == 0]
    call("POST", "/v1/appPriceSchedules", {
        "data": {"type": "appPriceSchedules", "relationships": {
            "app": {"data": {"type": "apps", "id": app}},
            "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
            "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
        "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None, "endDate": None},
                      "relationships": {"appPricePoint": {"data": {"type": "appPricePoints", "id": zero}}}}]})
    countries(app)


def product_names():
    """Fill in the names buyers see for the plan group and Lifetime. Never changes text that is there."""
    app = app_id()

    def fill(label, path, kind, relation, parent, ident, text):
        found = get(path)["data"]
        if not found:
            call("POST", f"/v1/{kind}", {"data": {
                "type": kind, "attributes": {"locale": "en-US", **text},
                "relationships": {relation: {"data": {"type": parent, "id": ident}}}}})
            found = get(path)["data"]
            print(f"{label}: added")
        else:
            print(f"{label}: already there, left alone")
        for x in found:
            a = x["attributes"]
            print(f"  {a['locale']}: {a['name']}" + (f" / {a['description']}" if a.get("description") else ""))

    for g in get(f"/v1/apps/{app}/subscriptionGroups", limit=20)["data"]:
        fill("Plan group", f"/v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations",
             "subscriptionGroupLocalizations", "subscriptionGroup", "subscriptionGroups", g["id"],
             {"name": "CurveCrew Premium"})
    for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"]:
        if i["attributes"]["productId"].endswith(".premium.lifetime"):
            fill("Lifetime", f"/v2/inAppPurchases/{i['id']}/inAppPurchaseLocalizations",
                 "inAppPurchaseLocalizations", "inAppPurchaseV2", "inAppPurchases", i["id"],
                 {"name": "Premium Lifetime", "description": "Every Premium feature, forever"})


def product_countries(path, kind):
    found = get(path).get("data")
    if not found:
        return "none chosen"
    ids = [t["id"] for t in get(f"/v1/{kind}/{found['id']}/availableTerritories", limit=200)["data"]]
    return ", ".join(ids) if len(ids) < 6 else f"{len(ids)} countries"


def countries(app):
    def of_app():
        a = get(f"/v1/apps/{app}/appAvailabilityV2")["data"]
        t = get(f"/v2/appAvailabilities/{a['id']}/territoryAvailabilities", include="territory", limit=200)["data"]
        on = [x["relationships"]["territory"]["data"]["id"] for x in t if x["attributes"]["available"]]
        print(f"COUNTRIES: app in {len(on)}" + (f" ({', '.join(on)})" if len(on) < 6 else ""))
    attempt("app countries", of_app)
    for g in get(f"/v1/apps/{app}/subscriptionGroups", limit=20)["data"]:
        for s in get(f"/v1/subscriptionGroups/{g['id']}/subscriptions", limit=50)["data"]:
            attempt(s["attributes"]["productId"], lambda: print("  " + s["attributes"]["productId"] + ":", product_countries(
                f"/v1/subscriptions/{s['id']}/subscriptionAvailability", "subscriptionAvailabilities")))
    for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"]:
        attempt(i["attributes"]["productId"], lambda: print("  " + i["attributes"]["productId"] + ":", product_countries(
            f"/v2/inAppPurchases/{i['id']}/inAppPurchaseAvailability", "inAppPurchaseAvailabilities")))

    def price():
        sched = get(f"/v1/apps/{app}/appPriceSchedule")["data"]["id"]
        r = get(f"/v1/appPriceSchedules/{sched}/manualPrices", include="appPricePoint,territory", limit=10)
        print("APP PRICE:", ", ".join("$" + x["attributes"]["customerPrice"] for x in r.get("included", [])
                                      if x["type"] == "appPricePoints") or "not set")
    attempt("app price", price)


def release_type(kind):
    v = editable_version(app_id())
    call("PATCH", f"/v1/appStoreVersions/{v['id']}", {"data": {
        "type": "appStoreVersions", "id": v["id"], "attributes": {"releaseType": kind}}})
    print("Release type:", get(f"/v1/appStoreVersions/{v['id']}")["data"]["attributes"]["releaseType"])


OPEN = ("PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "REJECTED", "DEVELOPER_REJECTED")
ITEM_KINDS = {"appStoreVersion": "appStoreVersions", "subscriptionGroupVersion": "subscriptionGroupVersions",
              "subscriptionVersion": "subscriptionVersions", "inAppPurchaseVersion": "inAppPurchaseVersions"}


def open_product_version(path, kind, relation, parent, ident):
    """Apple reviews a version of a product. Finds the open one, or starts it."""
    for v in get(path)["data"]:
        if v["attributes"]["state"] in OPEN:
            return v["id"]
    return call("POST", f"/v1/{kind}", {"data": {
        "type": kind, "relationships": {relation: {"data": {"type": parent, "id": ident}}}}})["data"]["id"]


def review_wanted(app):
    """Everything to send together, as (relation, id, name): the version, and any product Apple
    hasn't approved yet. Stops if a piece isn't ready."""
    v = next((x for x in versions(app)["data"] if x["attributes"]["appVersionState"] in OPEN), None)
    if not v:
        raise ApiError("no version is waiting to be submitted")
    build = get(f"/v1/appStoreVersions/{v['id']}/build").get("data")
    if not build:
        raise ApiError("the version has no build")
    number = build["attributes"]["version"]
    wanted = [("appStoreVersion", v["id"], f"version {v['attributes']['versionString']}, build {number}")]
    for g in get(f"/v1/apps/{app}/subscriptionGroups", limit=20)["data"]:
        plans = [s for s in get(f"/v1/subscriptionGroups/{g['id']}/subscriptions", limit=50)["data"]
                 if s["attributes"]["state"] != "APPROVED"]
        if not plans:
            continue
        wanted.append(("subscriptionGroupVersion", open_product_version(
            f"/v1/subscriptionGroups/{g['id']}/versions", "subscriptionGroupVersions",
            "subscriptionGroup", "subscriptionGroups", g["id"]), "plan group"))
        for s in plans:
            if s["attributes"]["state"] == "MISSING_METADATA":
                raise ApiError(f"{s['attributes']['productId']} is missing something")
            wanted.append(("subscriptionVersion", open_product_version(
                f"/v1/subscriptions/{s['id']}/versions", "subscriptionVersions",
                "subscription", "subscriptions", s["id"]), s["attributes"]["productId"]))
    for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"]:
        if i["attributes"]["state"] == "APPROVED":
            continue
        if i["attributes"]["state"] == "MISSING_METADATA":
            raise ApiError(f"{i['attributes']['productId']} is missing something")
        wanted.append(("inAppPurchaseVersion", open_product_version(
            f"/v2/inAppPurchases/{i['id']}/versions", "inAppPurchaseVersions",
            "inAppPurchase", "inAppPurchases", i["id"]), i["attributes"]["productId"]))
    return number, wanted


def review_items(submission):
    """What the draft holds, as {(relation, id)}."""
    held = set()
    for item in get(f"/v1/reviewSubmissions/{submission}/items", include=",".join(ITEM_KINDS), limit=50)["data"]:
        if item["attributes"].get("state") == "REMOVED":
            continue
        for relation, r in item.get("relationships", {}).items():
            if r.get("data"):
                held.add((relation, r["data"]["id"]))
    return held


def review_open(app):
    """The one submission that isn't finished, or None."""
    found = [r for r in get(f"/v1/apps/{app}/reviewSubmissions", limit=20)["data"] if r["attributes"]["state"] != "COMPLETE"]
    if len(found) > 1:
        raise ApiError(f"{len(found)} submissions are open; sort that out on Apple's website")
    if found and found[0]["attributes"]["state"] != "READY_FOR_REVIEW":
        raise ApiError(f"a submission is already {found[0]['attributes']['state']}")
    return found[0]["id"] if found else None


def review_draft():
    app = app_id()
    _, wanted = review_wanted(app)
    draft = review_open(app) or call("POST", "/v1/reviewSubmissions", {"data": {
        "type": "reviewSubmissions", "attributes": {"platform": "IOS"},
        "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]["id"]
    held = review_items(draft)
    for relation, ident, _ in wanted:
        if (relation, ident) not in held:
            call("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
                "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": draft}},
                relation: {"data": {"type": ITEM_KINDS[relation], "id": ident}}}}})
    held = review_items(draft)
    for relation, ident, name in wanted:
        print(f"  {'in the draft' if (relation, ident) in held else 'MISSING'}: {name}")
    print(f"The draft holds {len(held)} of {len(wanted)} things. Nothing was sent to Apple.")
    if held != {(r, i) for r, i, _ in wanted}:
        raise ApiError("the draft isn't right")


def review_submit(number):
    app = app_id()
    build, wanted = review_wanted(app)
    if build != number:
        raise ApiError(f"the version has build {build}, not {number}")
    draft = review_open(app)
    if not draft or review_items(draft) != {(r, i) for r, i, _ in wanted}:
        raise ApiError("the draft is missing or incomplete; run review-draft first")
    call("PATCH", f"/v1/reviewSubmissions/{draft}", {"data": {
        "type": "reviewSubmissions", "id": draft, "attributes": {"submitted": True}}})
    a = get(f"/v1/reviewSubmissions/{draft}")["data"]["attributes"]
    print(f"Sent to Apple with build {build}: {a['state']}, {a.get('submittedDate')}")


def png_size(raw):
    if raw[:8] != b"\x89PNG\r\n\x1a\n":
        raise ApiError("not a PNG")
    return int.from_bytes(raw[16:20], "big"), int.from_bytes(raw[20:24], "big")


def upload_picture(kind, relation, parent, ident, name, raw):
    made = call("POST", f"/v1/{kind}", {"data": {
        "type": kind, "attributes": {"fileName": name, "fileSize": len(raw)},
        "relationships": {relation: {"data": {"type": parent, "id": ident}}}}})["data"]
    for op in made["attributes"]["uploadOperations"]:
        part = raw[op["offset"]:op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=part, method=op["method"])
        for h in op["requestHeaders"]:
            req.add_header(h["name"], h["value"])
        urllib.request.urlopen(req, timeout=120).read()
    call("PATCH", f"/v1/{kind}/{made['id']}", {"data": {
        "type": kind, "id": made["id"],
        "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(raw).hexdigest()}}})
    for _ in range(40):
        state = get(f"/v1/{kind}/{made['id']}")["data"]["attributes"]["assetDeliveryState"]
        if state["state"] in ("COMPLETE", "FAILED"):
            break
        time.sleep(5)
    if state["state"] != "COMPLETE":
        raise ApiError(f"{name}: {state}")
    return made["id"]


def plans_picture(path):
    """The picture of the plans page that Apple's reviewer sees on each Premium product. Replaces an older one."""
    with open(path, "rb") as f:
        raw = f.read()
    width, height = png_size(raw)
    app, name = app_id(), os.path.basename(path)
    products = [(s, "subscriptionAppStoreReviewScreenshots", "subscription", "subscriptions", f"/v1/subscriptions/{s['id']}")
                for g in get(f"/v1/apps/{app}/subscriptionGroups", limit=20)["data"]
                for s in get(f"/v1/subscriptionGroups/{g['id']}/subscriptions", limit=50)["data"]]
    products += [(i, "inAppPurchaseAppStoreReviewScreenshots", "inAppPurchaseV2", "inAppPurchases", f"/v2/inAppPurchases/{i['id']}")
                 for i in get(f"/v1/apps/{app}/inAppPurchasesV2", limit=50)["data"]]
    failed = []

    def one(product, kind, relation, parent, base):
        where = f"{base}/appStoreReviewScreenshot"
        if review_picture(where) != "missing":
            call("DELETE", f"/v1/{kind}/{get(where)['data']['id']}")
        upload_picture(kind, relation, parent, product["id"], name, raw)
        state = get(base)["data"]["attributes"]["state"]
        print(f"{product['attributes']['productId']}: {width}x{height} picture {review_picture(where)}, product {state}")

    for p in products:
        try:
            one(*p)
        except ApiError as e:
            failed.append(p[0]["attributes"]["productId"])
            print(f"{failed[-1]}: {e}")
    if failed:
        raise ApiError(f"no picture on {', '.join(failed)}")


def screenshots(folder):
    files = sorted(f for f in os.listdir(folder) if f.lower().endswith(".png"))
    if not 1 <= len(files) <= 10:
        raise ApiError(f"need 1 to 10 PNGs, found {len(files)}")
    raws = [open(os.path.join(folder, f), "rb").read() for f in files]
    for f, raw in zip(files, raws):
        if png_size(raw) != (1320, 2868):
            raise ApiError(f"{f} is {png_size(raw)}, not 1320 x 2868")
    v = editable_version(app_id())
    locs = localizations(v["id"])
    if len(locs) != 1:
        raise ApiError(f"{len(locs)} languages on the listing; this handles one")
    sets = screenshot_sets(locs[0]["id"])["data"]
    old = next((s for s in sets if s["attributes"]["screenshotDisplayType"] == "APP_IPHONE_67"), None)
    old_ids = [r["id"] for r in old["relationships"]["appScreenshots"].get("data", [])] if old else []
    if len(old_ids) + len(files) > 10:
        raise ApiError(f"{len(old_ids)} pictures are there already; Apple allows 10 at a time")
    if old:
        set_id = old["id"]
    else:
        set_id = call("POST", "/v1/appScreenshotSets", {"data": {
            "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": "APP_IPHONE_67"},
            "relationships": {"appStoreVersionLocalization": {"data": {
                "type": "appStoreVersionLocalizations", "id": locs[0]["id"]}}}}})["data"]["id"]
    # New ones first, so a failed upload never leaves the listing empty.
    new_ids = [upload_picture("appScreenshots", "appScreenshotSet", "appScreenshotSets", set_id, f, raw) for f, raw in zip(files, raws)]
    for i in old_ids:
        call("DELETE", f"/v1/appScreenshots/{i}")
    call("PATCH", f"/v1/appScreenshotSets/{set_id}/relationships/appScreenshots",
         {"data": [{"type": "appScreenshots", "id": i} for i in new_ids]})
    print(f"Uploaded {len(new_ids)} pictures, removed {len(old_ids)} old ones")


COMMANDS = {"associated-domains": associated_domains, "year-code": year_code, "year-code-off": year_code_off, "month-code": month_code, "month-code-off": month_code_off, "review-draft": review_draft, "review-submit": review_submit,
            "plans-picture": plans_picture, "product-names": product_names, "free-download": free_download, "us-only": us_only, "listing": listing, "status": status, "crashes": crashes, "select-build": select_build, "new-version": new_version, "lifetime-codes": lifetime_codes, "lifetime-codes-off": lifetime_codes_off,
            "manual-release": lambda: release_type("MANUAL"),
            "auto-release": lambda: release_type("AFTER_APPROVAL"), "screenshots": screenshots}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    try:
        COMMANDS[sys.argv[1]](*sys.argv[2:])
    except ApiError as e:
        print("FAILED:", e)
        sys.exit(1)
