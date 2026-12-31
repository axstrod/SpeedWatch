#!/usr/bin/env python3
"""curvecrew.app and www.curvecrew.app forward to the same page on curvecrew.com.

  app_redirect.py check     read only: the domain, its DNS records and who answers for it
  app_redirect.py deploy    put up the small Worker, then point the two names at it

Touches only the Worker in app-redirect/ and those two names. Stops if either name
already has a DNS record or belongs to another Worker. Never touches curvecrew.com.
Needs CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID.
"""
import json, os, subprocess, sys, time, urllib.error, urllib.request

WORKER, ZONE = "curvecrew-app-redirect", "curvecrew.app"
NAMES = [ZONE, "www." + ZONE]
HERE = os.path.dirname(os.path.abspath(__file__))


def call(method, path, body=None):
    req = urllib.request.Request("https://api.cloudflare.com/client/v4/" + path, method=method,
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": "Bearer " + os.environ["CLOUDFLARE_API_TOKEN"].strip(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)["result"], None
    except urllib.error.HTTPError as e:
        return None, f"HTTP {e.code} {e.read().decode(errors='replace')[:500]}"


def account():
    return os.environ["CLOUDFLARE_ACCOUNT_ID"].strip()


def look():
    """What's there now. Returns the zone's id (or None) and why a deploy should stop (or None)."""
    print("account ends in", account()[-4:])
    zones, why = call("GET", f"zones?name={ZONE}")
    print("zone:", why or [(z["name"], z["status"], "account ends in " + z["account"]["id"][-4:]) for z in zones])
    zone = zones[0]["id"] if zones else None
    stop = None
    if zone:
        records, why = call("GET", f"zones/{zone}/dns_records?per_page=100")
        print("DNS records:", why or [(r["type"], r["name"], r["content"]) for r in records])
        if records and any(r["name"] in NAMES and r["type"] in ("A", "AAAA", "CNAME") for r in records):
            stop = "one of the names already has a DNS record"
    domains, why = call("GET", f"accounts/{account()}/workers/domains")
    print("Worker domains:", why or [(d["hostname"], d["service"]) for d in domains])
    ours = [d["hostname"] for d in domains or [] if d["hostname"] in NAMES and d["service"] == WORKER]
    if any(d["hostname"] in NAMES and d["service"] != WORKER for d in domains or []):
        stop = "one of the names belongs to another Worker"
    if len(ours) == 2:
        stop = None      # already set up by this script
    for n in NAMES + [ZONE + " NS"]:
        out = subprocess.run(["dig", "+short", *n.split()], capture_output=True, text=True).stdout.split()
        print("public DNS", n, out)
        if "NS" not in n and out and n not in ours:
            stop = stop or f"{n} already answers in public DNS"
    return zone, stop


def test():
    ok = True
    for url, want in (("https://curvecrew.app/privacy?a=1", "https://curvecrew.com/privacy?a=1"),
                      ("https://www.curvecrew.app/", "https://curvecrew.com/"), ("http://curvecrew.app/terms", None)):
        got = subprocess.run(["curl", "-s", "-m", "20", "-o", "/dev/null", "-w", "%{http_code} %{redirect_url}", url], capture_output=True, text=True).stdout
        print("test", url, "->", got)
        ok = ok and (want is None or got == "301 " + want)
    return ok


def deploy():
    zone, stop = look()
    if stop:
        sys.exit("FAILED: stopped before changing anything: " + stop)
    if not zone:
        sys.exit("FAILED: this key can't see curvecrew.app, so nothing was changed")
    subprocess.run(["npx", "--yes", "wrangler@4.177.0", "deploy", "--config", "wrangler.json", "--autoconfig=false"],
                   cwd=os.path.join(HERE, "app-redirect"), check=True)
    for n in NAMES:
        # Without an override flag, Cloudflare refuses a name that already has a record.
        done, why = call("PUT", f"accounts/{account()}/workers/domains",
                         {"environment": "production", "hostname": n, "service": WORKER, "zone_id": zone})
        print("domain", n, why or "attached")
        if why:
            sys.exit(1)
    for _ in range(4):      # certificates take a moment
        time.sleep(12)
        if test():
            return
    print("Set up, but not every test passes yet; run check again in a few minutes")


if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        look()
        test()
    elif sys.argv[1:] == ["deploy"]:
        deploy()
    else:
        sys.exit(__doc__)
