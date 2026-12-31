#!/usr/bin/env python3
"""Supabase chores for CurveCrew. Needs SUPABASE_ACCESS_TOKEN; no database password.

  db.py status                      read only: tables, database functions, Edge Functions
  db.py migrate <folder> <file>     run one new migration from <folder>/migrations
  db.py jwt <function>              print the flag that keeps an Edge Function's current
                                    "Verify JWT" setting when it is deployed again

migrate refuses files listed in APPLIED.txt, and refuses anything that can lose
data unless ALLOW_DATA_LOSS names that same file. Set it only after John says yes
to that file.
"""
import datetime, json, os, re, sys, urllib.error, urllib.parse, urllib.request

REF = "fmfqddazhjuqrdtvhekk"
API = f"https://api.supabase.com/v1/projects/{REF}"
LOSES_DATA = re.compile(
    r"\bdrop\s+(table|column|schema|type|view|materialized|sequence|extension|owned|database|role)\b"
    r"|\balter\s+table\b[^;]*\bdrop\s+(?!constraint\b|default\b|not\b)"
    r"|\btruncate\b|\bdelete\s+from\b|\balter\s+column\b[^;]*\btype\b|\bupdate\s+[\w.\"]+\s+set\b", re.I)


def call(method, path, body=None):
    req = urllib.request.Request(API + path, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("Authorization", "Bearer " + os.environ["SUPABASE_ACCESS_TOKEN"].strip())
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        sys.exit(f"FAILED: {method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:2000]}")


def read(sql):
    return call("POST", "/database/query", {"query": sql, "read_only": True})


def status():
    print("TABLES", ", ".join(r["t"] for r in read(
        "select tablename as t from pg_tables where schemaname = 'public' order by 1")))
    print("DATABASE FUNCTIONS", ", ".join(r["p"] for r in read(
        "select distinct proname as p from pg_proc where pronamespace = 'public'::regnamespace order by 1")))
    for f in call("GET", "/functions"):
        print("EDGE FUNCTION", f["slug"], "version", f.get("version"), "verify_jwt", f.get("verify_jwt"), "updated", f.get("updated_at"))


def strip(sql):
    """The statements without comments, quoted text or function bodies."""
    sql = re.sub(r"--[^\n]*|/\*.*?\*/", " ", sql, flags=re.S)
    sql = re.sub(r"(\$\w*\$).*?\1", lambda m: " body ", sql, flags=re.S)
    return re.sub(r"'(?:[^']|'')*'", "''", sql)


def risky(sql):
    # A do block runs at once, so its contents count; a function's body doesn't.
    blocks = " ".join(m.group(2) for m in re.finditer(r"\bdo\s+(\$\w*\$)(.*?)\1", sql, re.S | re.I))
    return sorted({" ".join(m.group(0).split())[:80] for s in (strip(sql), strip(blocks)) for m in LOSES_DATA.finditer(s)})


def migrate(folder, name):
    if not re.fullmatch(r"\d{4}_\w+\.sql", name):
        sys.exit("FAILED: give a file name like 0018_something.sql")
    with open(os.path.join(os.path.dirname(__file__), "../../supabase/APPLIED.txt")) as f:
        ours = f.read()
    theirs = os.path.join(folder, "APPLIED.txt")
    if os.path.isfile(theirs):
        with open(theirs) as f:
            ours += f.read()
    if name in ours.split():
        sys.exit(f"FAILED: {name} already ran on the live database")
    with open(os.path.join(folder, "migrations", name)) as f:
        sql = f.read()
    found = risky(sql)
    if found and os.environ.get("ALLOW_DATA_LOSS") != name:
        sys.exit(f"FAILED: {name} could change or remove existing data, so John has to say yes first: {found}")
    # All or nothing, unless the file handles its own transaction.
    if not re.search(r"^\s*(begin|commit)\s*;", strip(sql), re.I | re.M):
        sql = "begin;\n" + sql + "\n;commit;"
    call("POST", "/database/query", {"query": sql})
    print(f"{name} ran. Add it to supabase/APPLIED.txt.")


# New functions that only signed-in app users call: Verify JWT on, like spot-car.
CHECKED_FIRST_TIME = {"photo-check"}


def jwt(name):
    current = next((f for f in call("GET", "/functions") if f["slug"] == name), None)
    if current is None and name in CHECKED_FIRST_TIME:
        return print("")
    if current is None:
        sys.exit(f"FAILED: {name} isn't deployed yet; choose its Verify JWT setting by hand the first time")
    print("" if current["verify_jwt"] else "--no-verify-jwt")


def photo_checks():
    """Read only: counts left in the photo feed's tables, and what each AI photo check cost in tokens."""
    q = """select (select count(*) from posts p where not exists (select 1 from auth.users u where u.id = p.author)) as posts_without_author,
      (select count(*) from posts where check_by is not null) as feed_posts, (select count(*) from photo_checks) as photo_checks,
      (select count(*) from photo_holds) as photo_holds, (select count(*) from removed_photos) as removed_photos,
      (select count(*) from reports) as reports"""
    print(json.dumps(call("POST", "/database/query", {"query": q})))
    now = datetime.datetime.now(datetime.timezone.utc)
    logs = call("GET", "/analytics/endpoints/logs.all?" + urllib.parse.urlencode({
        "sql": "select timestamp, event_message from function_logs where event_message like '%photo-check tokens%' order by timestamp desc limit 200",
        "iso_timestamp_start": (now - datetime.timedelta(hours=23)).isoformat(), "iso_timestamp_end": now.isoformat()}))
    if logs.get("error"):
        print("logs:", str(logs["error"])[:400])
    pairs = [tuple(map(int, m.groups())) for r in logs.get("result") or [] if (m := re.search(r"tokens (\d+) (\d+)", r["event_message"]))]
    print(len(pairs), "checks; average input", sum(p[0] for p in pairs) / max(1, len(pairs)), "output", sum(p[1] for p in pairs) / max(1, len(pairs)))


COMMANDS = {"photo-checks": photo_checks, "status": status, "migrate": migrate, "jwt": jwt}
if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    COMMANDS[sys.argv[1]](*sys.argv[2:])
