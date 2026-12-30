#!/usr/bin/env python3
"""Codemagic builds for CurveCrew. Needs CODEMAGIC_API_TOKEN.

  codemagic.py list                        recent builds and the Mac minutes they used this month
  codemagic.py start <workflow> <branch>   testflight, tests or another id from codemagic.yaml
  codemagic.py show <build id>             one build and its steps
  codemagic.py cancel <build id>

The free plan is 250 Mac minutes a month, so nothing starts a build except "start".
John allows at most 100 paid ones on top, so "start" refuses a build that would
likely go past 350. With PAY_AS_YOU_GO off, it keeps 30 free ones and stops at 220.
"""
import base64, datetime, io, json, os, re, subprocess, sys, time, urllib.error, urllib.request, zipfile

API = "https://codemagic.io/api/v3"
FREE_MINUTES = 250
SPARE_MINUTES = 30
# John turned on pay as you go in Codemagic on 2026-12-30 and wants at most 100
# paid minutes a month. Set this to False if he turns it off again. Later that day,
# at 338 used, he allowed at most $8 more: 75 minutes at $0.095 plus room for tax.
PAY_AS_YOU_GO = True
PAID_MINUTES = 163 if time.strftime("%Y-%m", time.gmtime()) == "2026-12" else 100


def month_limit():
    return FREE_MINUTES + PAID_MINUTES if PAY_AS_YOU_GO else FREE_MINUTES - SPARE_MINUTES

UNKNOWN_BUILD = 20  # guess for a workflow that has not finished a build this month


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


def report(build):
    """report.txt from the build's artifacts: what the test script printed."""
    for a in call("GET", f"/builds/{build}")["data"]["artifacts"]:
        if a["name"].endswith(".zip"):
            with urllib.request.urlopen(a["short_lived_download_url"], timeout=120) as r:
                z = zipfile.ZipFile(io.BytesIO(r.read()))
            for n in z.namelist():
                if n.endswith("report.txt"):
                    print(z.read(n).decode(errors="replace")[-60000:])
                elif n.endswith(("unit.log", "taps.log")):
                    print("==", n)
                    print(failures(z.read(n).decode(errors="replace")))


def failures(log):
    """What went wrong in an xcodebuild log, and how many tests ran."""
    lines = [l for l in log.splitlines()
             if re.search(r"error:|Fatal error|Test Case .*failed|Executed \d+ test|(TEST|BUILD) [A-Z ]*(SUCCEEDED|FAILED)|Restarting after|\(\d+ failures?\)", l)]
    return "\n".join(l[:500] for l in dict.fromkeys(lines))[-15000:] + "\n-- end of the log --\n" + log[-2500:]


def picture(build, name):
    """A screenshot from the build's artifacts, as base64 text."""
    for a in call("GET", f"/builds/{build}")["data"]["artifacts"]:
        if a["name"].endswith(".zip"):
            with urllib.request.urlopen(a["short_lived_download_url"], timeout=60) as r:
                z = zipfile.ZipFile(io.BytesIO(r.read()))
            for n in z.namelist():
                if n.endswith("/" + name) or n == name:
                    # Small enough for the job log.
                    subprocess.run([sys.executable, "-m", "pip", "install", "-q", "--break-system-packages", "pillow"], check=True, env={"PATH": os.environ["PATH"]})
                    import site; sys.path.append(site.getusersitepackages())
                    from PIL import Image
                    im, out = Image.open(io.BytesIO(z.read(n))).convert("RGB"), io.BytesIO()
                    im.thumbnail((900, 1300))
                    im.save(out, "JPEG", quality=80)
                    return base64.encodebytes(out.getvalue()).decode()
    return "no such picture"


def whole_file(build, name):
    """One text file from the build's artifacts, complete."""
    for a in call("GET", f"/builds/{build}")["data"]["artifacts"]:
        if a["name"].endswith((".zip", name)):
            with urllib.request.urlopen(a["short_lived_download_url"], timeout=120) as r:
                data = r.read()
            if a["name"].endswith(name):
                return data.decode(errors="replace")
            z = zipfile.ZipFile(io.BytesIO(data))
            for n in z.namelist():
                if n.split("/")[-1] == name:
                    return z.read(n).decode(errors="replace")
    return "no such file"


def sheet(build):
    """All of the build's screenshots side by side in one picture, as base64 text."""
    subprocess.run([sys.executable, "-m", "pip", "install", "-q", "--break-system-packages", "pillow"], check=True, env={"PATH": os.environ["PATH"]})
    import site; sys.path.append(site.getusersitepackages())
    from PIL import Image
    shots = []
    for a in call("GET", f"/builds/{build}")["data"]["artifacts"]:
        if a["name"].endswith(".zip"):
            with urllib.request.urlopen(a["short_lived_download_url"], timeout=120) as r:
                z = zipfile.ZipFile(io.BytesIO(r.read()))
            print("FILES", z.namelist())
            for n in sorted(z.namelist()):
                if n.endswith(".png"):
                    im = Image.open(io.BytesIO(z.read(n))).convert("RGB")
                    im.thumbnail((420, 920))
                    shots.append(im)
    if not shots:
        return "no pictures"
    rows = [shots[i:i + 5] for i in range(0, len(shots), 5)]
    out = Image.new("RGB", (5 * 430, 930 * len(rows)), "white")
    for y, row in enumerate(rows):
        for x, im in enumerate(row):
            out.paste(im, (x * 430, y * 930))
    b = io.BytesIO()
    out.save(b, "JPEG", quality=75)
    return base64.encodebytes(b.getvalue()).decode()


def flags(build):
    """Which compile conditions and build number the archive was made with."""
    for a in call("GET", f"/builds/{build}")["data"]["artifacts"]:
        if a["name"].endswith(".zip"):
            with urllib.request.urlopen(a["short_lived_download_url"], timeout=60) as r:
                z = zipfile.ZipFile(io.BytesIO(r.read()))
            print(z.namelist())
            for n in z.namelist():
                if n.endswith("archive.log"):
                    log = z.read(n).decode(errors="replace")
                    print(n, len(log), "characters")
                    print("CRASH_REPORT mentions:", log.count("CRASH_REPORT"))
                    print("swift compile commands:", len(re.findall(r"swiftc |swift-frontend ", log)))
                    print("-D flags:", sorted(set(re.findall(r"\s-D\s?([A-Z_]+)", log))))
                    print("command:", re.findall(r"xcodebuild archive.*|CURRENT_PROJECT_VERSION ?=.*", log)[:4])
                    print("ARCHIVE SUCCEEDED" in log)


def show(build):
    if build.endswith(":flags"):
        return flags(build.split(":")[0])
    if build.endswith(":all"):
        return print(sheet(build.split(":")[0]))
    if build.endswith((".txt", ".log")):   # <build>:<file name>
        return print(whole_file(*build.split(":", 1)))
    if ":" in build:                       # <build>:<picture name>
        return print(picture(*build.split(":", 1)))
    print(json.dumps(call("GET", f"/builds/{build}"), indent=1)[:6000])
    print(json.dumps(call("GET", f"/builds/{build}/actions"), indent=1)[:12000])
    report(build)


def when(text):
    return datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))


def older_api(query):
    req = urllib.request.Request(f"https://api.codemagic.io/builds?{query}",
                                 headers={"x-auth-token": os.environ["CODEMAGIC_API_TOKEN"].strip()})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)["builds"]


def month_builds(a, ask=older_api):
    """(all builds found, this month's as (workflow, status, done, minutes)). None if the minutes can't be known."""
    # The new API lists builds for teams only, and John's account is personal, so
    # this uses the older one. It answers with the newest 30 at most.
    now = datetime.datetime.now(datetime.timezone.utc)
    month = now.strftime("%Y-%m")
    found, query = {}, f"appId={a['id']}"
    try:
        for page in range(20):
            some = ask(query + (f"&skip={30 * page}" if page else ""))
            new = [b for b in some if b["_id"] not in found]
            found.update((b["_id"], b) for b in new)
            print(f"page {page}: {len(some)} builds, {len(new)} new") if page else None
            if len(some) < 30 or (some[-1].get("startedAt") or month) < month:
                break
            if not new:
                print("Older builds this month can't be listed")
                return None
    except urllib.error.HTTPError as e:
        print(f"The older API answered HTTP {e.code}")
        return None
    builds = list(found.values())
    this_month = []
    for b in builds:
        begun, end = b.get("startedAt"), b.get("finishedAt")
        b["used"] = ((when(end) if end else now) - when(begun)).total_seconds() / 60 if begun else 0
        # A build that is still waiting has no start time but will use minutes too.
        if not end or (begun or "").startswith(month):
            this_month.append((b.get("fileWorkflowId") or b.get("workflowId"), b.get("status"), bool(end), b["used"]))
    return builds, this_month


def expected(workflow, this_month):
    """Minutes the workflow likely takes: its longest finished build this month."""
    return max((m for w, status, _, m in this_month if w == workflow and status == "finished"), default=UNKNOWN_BUILD)


def likely_total(this_month):
    """Minutes used, counting builds still going as if they take their usual time."""
    return sum(m if done else max(m, expected(w, this_month)) for w, _, done, m in this_month)


def listing():
    a = app()
    found = month_builds(a)
    if not found:
        return show(a["last_build_id"])
    builds, this_month = found
    for b in builds:
        print(b.get("_id"), b.get("status"), b.get("fileWorkflowId") or b.get("workflowId"), b.get("branch"),
              b.get("startedAt"), f"{b['used']:.0f} min")
    print(f"About {likely_total(this_month):.0f} of {FREE_MINUTES} free minutes used this month, counting the "
          f"{len(builds)} builds listed and running ones at their usual length. Builds stop at {month_limit()}.")


def start(workflow, branch):
    if not re.fullmatch(r"[\w-]+", workflow) or not re.fullmatch(r"[\w./-]+", branch):
        sys.exit("FAILED: odd workflow or branch name")
    a = app()
    found = month_builds(a)
    if not found:
        sys.exit("FAILED: can't tell how many minutes are used, so no build was started")
    used, needs, limit = likely_total(found[1]), expected(workflow, found[1]), month_limit()
    print(f"About {used:.0f} minutes used this month; {workflow} likely takes up to {needs:.0f}; limit {limit}")
    if used + needs > limit:
        sys.exit("FAILED: not started. " + (f"John allows {PAID_MINUTES} paid minutes a month on top of the {FREE_MINUTES} free ones."
                 if PAY_AS_YOU_GO else f"John wants {SPARE_MINUTES} of the {FREE_MINUTES} free minutes always left over."))
    print(json.dumps(call("POST", f"/apps/{a['id']}/builds", {"workflow_id": workflow, "branch": branch}), indent=1))


COMMANDS = {"list": listing, "start": start, "show": show,
            "cancel": lambda b: print(call("POST", f"/builds/{b}/cancel") or "cancelled")}
if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    COMMANDS[sys.argv[1]](*sys.argv[2:])
