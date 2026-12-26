#!/usr/bin/env python3
"""Codemagic builds for CurveCrew. Needs CODEMAGIC_API_TOKEN.

  codemagic.py list                        recent builds and the Mac minutes they used this month
  codemagic.py start <workflow> <branch>   testflight, tests or another id from codemagic.yaml
  codemagic.py show <build id>             one build and its steps
  codemagic.py cancel <build id>

The free plan is 250 Mac minutes a month, so nothing starts a build except "start".
"""
import datetime, json, os, re, sys, urllib.error, urllib.request

API = "https://codemagic.io/api/v3"
FREE_MINUTES = 250


def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("x-auth-token", os.environ["CODEMAGIC_API_TOKEN"].strip())
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"FAILED: {method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:1500]}")


def rows(answer):
    return answer.get("data", answer) if isinstance(answer, dict) else answer


def app():
    apps = rows(call("GET", "/user/apps"))
    match = [a for a in apps if "speedwatch" in json.dumps(a).lower() or "curvecrew" in json.dumps(a).lower()]
    if len(match) != 1:
        sys.exit(f"FAILED: expected one CurveCrew app, found {len(match)}: {json.dumps(apps)[:1500]}")
    return match[0]


def show(build):
    print(json.dumps(call("GET", f"/builds/{build}"), indent=1)[:6000])
    print(json.dumps(call("GET", f"/builds/{build}/actions"), indent=1)[:12000])


def when(text):
    return datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))


def listing():
    # The new API lists builds for teams only, and John's account is personal, so
    # this uses the older one.
    a = app()
    req = urllib.request.Request(f"https://api.codemagic.io/builds?appId={a['id']}",
                                 headers={"x-auth-token": os.environ["CODEMAGIC_API_TOKEN"].strip()})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            builds = json.load(r)["builds"]
    except urllib.error.HTTPError as e:
        print(f"The older API answered HTTP {e.code}, so only the last build can be shown")
        return show(a["last_build_id"])
    month, minutes = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m"), 0.0
    for b in builds:
        start, end = b.get("startedAt"), b.get("finishedAt")
        used = (when(end) - when(start)).total_seconds() / 60 if start and end else 0
        minutes += used if (start or "").startswith(month) else 0
        print(b.get("_id"), b.get("status"), b.get("fileWorkflowId") or b.get("workflowId"), b.get("branch"), start, f"{used:.0f} min")
    print(f"About {minutes:.0f} of {FREE_MINUTES} free minutes used this month, counting the {len(builds)} builds listed")


def start(workflow, branch):
    if not re.fullmatch(r"[\w-]+", workflow) or not re.fullmatch(r"[\w./-]+", branch):
        sys.exit("FAILED: odd workflow or branch name")
    print(json.dumps(call("POST", f"/apps/{app()['id']}/builds", {"workflow_id": workflow, "branch": branch}), indent=1))


COMMANDS = {"list": listing, "start": start, "show": show,
            "cancel": lambda b: print(call("POST", f"/builds/{b}/cancel") or "cancelled")}
if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    COMMANDS[sys.argv[1]](*sys.argv[2:])
