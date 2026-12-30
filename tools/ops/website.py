#!/usr/bin/env python3
"""Prepares website/ for `wrangler deploy` to the existing "curvecrew" Worker.

  website.py status                             read only: the Worker and its domains
  website.py <website folder> <output folder>

Copies the site without its README and writes a wrangler.json that repeats the
Worker's current settings, so a deploy changes the files and nothing else. It
never mentions routes, domains, DNS or email. Needs CLOUDFLARE_API_TOKEN and
CLOUDFLARE_ACCOUNT_ID.
"""
import json, os, shutil, sys, urllib.error, urllib.request

NAME = "curvecrew"
PAGES = ["index.html", "privacy.html", "terms.html", "safety.html", "support.html", "404.html", "style.css"]


def get(path, base=f"workers/scripts/{NAME}/"):
    url = f"https://api.cloudflare.com/client/v4/accounts/{os.environ['CLOUDFLARE_ACCOUNT_ID'].strip()}/{base}{path}"
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + os.environ["CLOUDFLARE_API_TOKEN"].strip()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)["result"]
    except urllib.error.HTTPError as e:
        sys.exit(f"FAILED: reading the Worker's {path}: HTTP {e.code} {e.read().decode(errors='replace')[:800]}")


def status():
    print("settings:", json.dumps(get("settings")))
    print("workers.dev:", json.dumps(get("subdomain")))
    for d in get("domains", "workers/"):
        print("domain:", d.get("hostname"), "->", d.get("service"))
    print("latest deployment:", json.dumps(get("deployments")["deployments"][:1]))


def skipped(_, names):
    """Leaves out the README and hidden files, but not .well-known (Apple reads the link file there)."""
    return [n for n in names if n == "README.md" or (n.startswith(".") and n != ".well-known")]


def main(source, out):
    missing = [p for p in PAGES if not os.path.isfile(os.path.join(source, p))]
    if missing:
        sys.exit(f"FAILED: the site is missing {missing}")
    settings, subdomain = get("settings"), get("subdomain")
    print("current settings:", json.dumps(settings))
    print("current workers.dev:", json.dumps(subdomain))
    # An assets-only Worker has no code to lose. Anything more needs a person to look.
    extra = [b for b in settings.get("bindings", []) if b.get("type") != "assets"]
    if extra:
        sys.exit(f"FAILED: the Worker has bindings this would drop: {extra}")
    shutil.copytree(source, os.path.join(out, "public"), ignore=skipped)
    config = {
        "name": NAME,
        "compatibility_date": settings.get("compatibility_date") or "2026-12-01",
        "workers_dev": bool(subdomain.get("enabled")),
        "preview_urls": bool(subdomain.get("previews_enabled")),
        "assets": {"directory": "public", "html_handling": "auto-trailing-slash", "not_found_handling": "404-page"},
    }
    with open(os.path.join(out, "wrangler.json"), "w") as f:
        json.dump(config, f, indent=1)
    print("deploying with", json.dumps(config))


if __name__ == "__main__":
    if sys.argv[1:] == ["status"]:
        sys.exit(status())
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
