#!/usr/bin/env python3
"""Checks migration 0023 on a scratch Postgres that has every migration loaded.

  PSQL="psql -h /tmp/pgt -p 5599 -U postgres" convoy_invites.py

Never point this at the live database: it makes made-up accounts.
"""
import json, os, shlex, subprocess, sys

PSQL = shlex.split(os.environ["PSQL"]) + ["-v", "ON_ERROR_STOP=1", "-qtA"]
fails = 0


def sql(q, who=None, role="authenticated"):
    pre = "" if role == "owner" else f"set role {role}; set request.jwt.claim.sub = '{who or ''}';"
    r = subprocess.run(PSQL, input=pre + q, capture_output=True, text=True)
    return ("ERR " + r.stderr.split("ERROR:")[1].split("\n")[0].strip()) if r.returncode else r.stdout.strip()


def ok(name, cond, got=""):
    global fails
    fails += not cond
    print("ok  " if cond else "FAIL", name, "" if cond else got)


def user(h):
    u = sql("insert into auth.users default values returning id", role="owner")
    sql(f"insert into profiles (id, handle) values ('{u}', '{h}_{u[:6]}')", role="owner")
    return u


def start(who, name="Sunday run"):
    return json.loads(sql(f"select to_jsonb(start_convoy('{name}'))", who))


def enter(who, code=None, id=None):
    a = f"p_code => '{code}'" if code else f"p_id => '{id}'"
    r = sql(f"select enter_convoy({a})", who)
    return r if r.startswith("ERR") else json.loads(r)


def control(who, c, args):
    r = sql(f"select to_jsonb(set_convoy_invite('{c}', {args}))", who)
    return r if r.startswith("ERR") else json.loads(r)


def pos(who, c):
    return sql(f"select update_convoy_position('{c}', 37.3, -121.8, 90)", who)


def seen(who, c):
    return int(sql(f"select count(*) from convoy_positions where convoy_id = '{c}'", who))


lead, ann, bob, cat, dan = (user(h) for h in ("lead", "ann", "bob", "cat", "dan"))
v = start(lead); c, code = v["id"], v["code"]

# Private link
p = sql(f"select convoy_invite('{code.lower()}')", role="anon")
ok("web page sees the convoy without an account", json.loads(p)["drivers"] == 1, p)
ok("the preview has no places or ids", set(json.loads(p)) == {"name", "leader", "area", "ask_first", "drivers", "expires_at"}, p)
ok("wrong code shows nothing", sql("select convoy_invite('AAAAAAAAAA')", role="anon") == "")
ok("web page can't join", "permission denied" in sql(f"select enter_convoy('{code}')", role="anon"))
ok("web page can't list", "permission denied" in sql("select * from public_convoys()", role="anon"))
ok("private is not listed", sql("select count(*) from public_convoys()", ann) == "0")
ok("private can't be entered by id", str(enter(ann, id=c)).startswith("ERR"))
ok("link joins", enter(ann, code)["status"] == "joined")
ok("joining twice is fine", enter(ann, code)["status"] == "joined")
pos(lead, c); pos(ann, c)
ok("members see positions", seen(ann, c) == 2 and seen(lead, c) == 2)
ok("others see none", seen(bob, c) == 0)

# Only the leader controls it
ok("a member can't change the link", str(control(ann, c, "0")).startswith("ERR"))
ok("a member can't remove people", sql(f"select remove_convoy_member('{c}', '{lead}')", ann).startswith("ERR"))
ok("a member can't write the table", sql(f"update convoys set is_public = true where id = '{c}'", lead).startswith("ERR")
   or sql(f"select is_public from convoys where id = '{c}'", role="owner") == "f")
ok("requests can't be read directly", "permission denied" in sql("select * from convoy_requests", lead))

# Expiry
control(lead, c, "0")
ok("off: page shows nothing", sql(f"select convoy_invite('{code}')", role="anon") == "")
ok("off: nobody joins", "expired" in str(enter(bob, code)))
ok("off: old apps can't either", "expired" in sql(f"select join_convoy('{code}')", bob))
ok("off: members stay", enter(ann, code)["status"] == "joined" and seen(ann, c) == 2)
ok("8 days is refused", "7 days" in str(control(lead, c, "192")))
h = sql(f"select round(extract(epoch from (to_jsonb(set_convoy_invite('{c}', 24)) ->> 'invite_expires_at')::timestamptz - now()) / 3600)", lead)
ok("24 hours", h == "24", h)
sql(f"update convoys set invite_expires_at = now() - interval '1 second' where id = '{c}'", role="owner")
ok("runs out by itself", "expired" in str(enter(bob, code)))
control(lead, c, "4")
new = control(lead, c, "p_new_link => true")["code"]
ok("new link stops the old one", new != code and "link was changed" in str(enter(bob, code)))
code = new

# Ask first
control(lead, c, "p_ask_first => true")
w = enter(bob, code)
ok("ask first waits", w["status"] == "waiting" and "code" not in json.dumps(w), w)
ok("waiting sees nothing", seen(bob, c) == 0 and pos(bob, c).startswith("ERR")
   and sql(f"select count(*) from convoys where id = '{c}'", bob) == "0")
ok("old apps are told to update", "update CurveCrew" in sql(f"select join_convoy('{code}')", cat))
ok("... and leave no request", bob in sql(f"select user_id from convoy_waiting('{c}')", lead) and cat not in sql(f"select user_id from convoy_waiting('{c}')", lead))
ok("only the leader sees who waits", sql(f"select count(*) from convoy_waiting('{c}')", ann) == "0")
ok("bob can't let himself in", sql(f"select answer_convoy_request('{c}', '{bob}', true)", bob).startswith("ERR"))
sql(f"select answer_convoy_request('{c}', '{bob}', true)", lead)
ok("let in", enter(bob, code)["status"] == "joined")
enter(cat, code); sql(f"select answer_convoy_request('{c}', '{cat}', false)", lead)
ok("turned down stays out", "let you in" in str(enter(cat, code)))
sql(f"select cancel_convoy_request('{c}')", cat)
ok("cancelling doesn't clear a no", "let you in" in str(enter(cat, code)))
enter(dan, code); sql(f"select cancel_convoy_request('{c}')", dan)
sql(f"select answer_convoy_request('{c}', '{dan}', true)", lead)
ok("a cancelled request can't be approved", seen(dan, c) == 0)
ok("the leader can't add someone who never asked", sql(f"select count(*) from convoy_members where user_id = '{dan}'", role="owner") == "0")

# Public
control(lead, c, "p_public => true, p_ask_first => false, p_area => ' Los Gatos '")
row = sql("select name, area, drivers from public_convoys()", dan)
ok("public is listed", row == "Sunday run|Los Gatos|3", row)
ok("not to members or people turned down", sql("select count(*) from public_convoys()", ann) == "0" and sql("select count(*) from public_convoys()", cat) == "0")
ok("from the list you always wait", enter(dan, id=c)["status"] == "waiting" and seen(dan, c) == 0)
ok("the link still joins at once, clearing the request", enter(dan, code)["status"] == "joined"
   and sql(f"select count(*) from convoy_waiting('{c}')", lead) == "0")
ok("bad words are refused", "words" in str(control(lead, c, "p_area => 'fuck this'")))
control(lead, c, "0")
ok("expired is not listed", sql("select count(*) from public_convoys()", user("eve")) == "0")
control(lead, c, "4")

# Removing, blocking, pausing
r = json.loads(sql(f"select to_jsonb(remove_convoy_member('{c}', '{dan}'))", lead))
ok("removed: gone, link changed", seen(dan, c) == 0 and r["code"] != code)
code = r["code"]
ok("removed: can't return by link or list", "let you in" in str(enter(dan, code)) and "let you in" in str(enter(dan, id=c)))
sql(f"insert into blocks (blocker, blocked) values ('{ann}', '{bob}')", ann)
pos(bob, c); pos(ann, c)
ok("blocked people don't see each other", seen(ann, c) == 2 and seen(bob, c) == 2 and seen(lead, c) == 3,
   (seen(ann, c), seen(bob, c), seen(lead, c)))
fay = user("fay"); sql(f"insert into blocks (blocker, blocked) values ('{lead}', '{fay}')", lead)
ok("the leader's block hides the convoy", "expired" in str(enter(fay, code)) and sql("select count(*) from public_convoys()", fay) == "0")
sql(f"select pause_convoy('{c}')", bob)
ok("pausing hides you but keeps you in", seen(lead, c) == 2 and enter(bob, code)["status"] == "joined")

# Reports
gil, hal, ivy = user("gil"), user("hal"), user("ivy")
for i, u in enumerate((gil, hal, ivy)):
    e = sql(f"insert into reports (target_type, target_id, reason) values ('convoy', '{c}', 'spam')", u)
    sql(f"update reports set ip_hash = 'net{i}' where reporter = '{u}'", role="owner")
    if i == 1: ok("two reports don't hide it", sql(f"select hidden from convoys where id = '{c}'", role="owner") == "f")
ok("three reports take it off the list", sql("select count(*) from public_convoys()", gil) == "0", e)
ok("... for good", "reported" in str(control(lead, c, "p_public => true")))

# Full, and ending
control(lead, c, "4")
for i in range(30 - int(sql(f"select count(*) from convoy_members where convoy_id = '{c}'", role="owner"))):
    enter(user(f"u{i}"), code)
ok("30 at most", "full" in str(enter(gil, code)))
sql(f"select leave_convoy('{c}')", bob)
ok("leaving frees a place", enter(gil, code)["status"] == "joined")
sql(f"select leave_convoy('{c}')", lead)
ok("the leader ends it", "ended" in str(enter(hal, code)) and sql(f"select convoy_invite('{code}')", role="anon") == ""
   and sql(f"select count(*) from convoy_positions where convoy_id = '{c}'", role="owner") == "0")

# A convoy from before this migration keeps the 12-hour rule
o = start(lead)
sql(f"update convoys set invite_expires_at = null, started_at = now() - interval '13 hours' where id = '{o['id']}'", role="owner")
ok("old convoys keep the 12-hour rule", "expired" in str(enter(ann, o["code"])))
sql(f"update convoys set started_at = now() - interval '11 hours' where id = '{o['id']}'", role="owner")
ok("... and work inside it", "ERR" not in sql(f"select join_convoy('{o['code']}')", ann))
ok("people without a handle can't join", "handle" in str(enter(sql("insert into auth.users default values returning id", role="owner"), o["code"])))
sys.exit(f"{fails} failed" if fails else print("all passed"))
