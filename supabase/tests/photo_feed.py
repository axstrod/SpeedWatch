#!/usr/bin/env python3
"""Checks migration 0024. Run it with: supabase/tests/scratch.sh photo_feed.py"""
import os, shlex, subprocess, sys

PSQL = shlex.split(os.environ["PSQL"]) + ["-v", "ON_ERROR_STOP=1", "-qtA"]
fails = 0


def sql(q, who=None, role="authenticated", ip=None):
    pre = "" if role == "owner" else f"set role {role}; set request.jwt.claim.sub = '{who or ''}';"
    if ip:
        pre += f"set request.headers = '{{\"cf-connecting-ip\": \"{ip}\"}}';"
    r = subprocess.run(PSQL, input=pre + q, capture_output=True, text=True)
    return ("ERR " + r.stderr.split("ERROR:")[1].split("\n")[0].strip()) if r.returncode else r.stdout.strip()


def own(q): return sql(q, role="owner")


def ok(name, cond, got=""):
    global fails
    fails += not cond
    print("ok  " if cond else "FAIL", name, "" if cond else got)


def user(h):
    u = own("insert into auth.users default values returning id")
    own(f"insert into profiles (id, handle, car) values ('{u}', '{h}', 'Miata')")
    return u


n = 0
def post(who, by="ai", extra="", vals=""):
    global n
    n += 1
    c = f"'{by}'" if by else "null"
    return sql(f"insert into posts (photo_key, caption, check_by{extra}) values ('{who}/{n}.jpg', 'hi', {c}{vals}) returning id", who)


def feed(who, args=""): return [l.split("|") for l in sql(f"select id, handle, status, likes, liked, comments, blocked from feed({args})", who).splitlines()]
def status(p): return own(f"select status || '/' || (checked_at is not null) from posts where id = '{p}'")
def check(p, v, sha="null"):
    c = sql(f"select photo_key from claim_photo_check('{p}')", role="service_role")
    return c, sql(f"select finish_photo_check('{p}', '{v}', 'why', {sha})", role="service_role")


ann, bob, cat, dan, boss = (user(h) for h in ("ann_1", "bob_1", "cat_1", "dan_1", "john_x"))
own(f"insert into admins values ('{boss}'); update app_settings set value = '1000' where key = 'feed_pages_per_day'")

# Old apps
ok("a post with no road, spot or check is refused", "posts_check" in post(ann, None))
old = post(ann, None, ", spot_id", ", 's1'")
ok("an old app's spot photo still shows on the spot", status(old) == "visible/false", status(old))
ok("but never in the feed", feed(bob) == [], feed(bob))

# The check
p = post(ann)
ok("a new post waits", status(p) == "pending/false", status(p))
ok("nobody else sees it", feed(bob) == [] and sql(f"select count(*) from posts where id = '{p}'", bob) == "0")
ok("the poster does", feed(ann)[0][2] == "pending")
ok("users can't approve it", sql(f"update posts set status = 'visible' where id = '{p}'", ann).startswith("ERR"))
ok("or say it was checked", post(ann, "ai", ", checked_at", ", now()").startswith("ERR"))
ok("or run the check", sql(f"select * from claim_photo_check('{p}')", ann).startswith("ERR permission")
   and sql(f"select finish_photo_check('{p}', 'allow', '', null)", ann).startswith("ERR permission"))
ok("nobody can comment on it yet", sql(f"insert into comments (post_id, body) values ('{p}', 'x')", bob).startswith("ERR"))
got = check(p, "allow", "'aaa'")
ok("allowed posts go live", got[1] == "allow" and status(p) == "visible/true", (got, status(p)))
ok("a finished check can't run again", sql(f"select * from claim_photo_check('{p}')", role="service_role") == "")
ok("everyone sees it", [r[0] for r in feed(bob)] == [p])
q = post(ann)
sql(f"select * from claim_photo_check('{q}')", role="service_role")
ok("two phones can't start the same check twice", sql(f"select * from claim_photo_check('{q}')", role="service_role") == "")
ok("the daily cap on checks holds", own(f"update photo_checks set last_try = now() - interval '1 minute' where post_id = '{q}'") == ""
   and sql(f"select * from claim_photo_check('{q}', 1)", role="service_role") == "")
ok("a stuck check is picked up", sql("select * from stuck_photo_checks()", role="service_role") == q)
ok("blocked photos stay hidden", check(q, "block")[1] == "block" and status(q) == "hidden/false" and feed(ann)[0][6] == "t")
when = sql(f"insert into posts (photo_key, check_by, created_at) values ('{ann}/t.jpg', 'ai', '2099-01-01') returning created_at < now() + interval '1 minute'", ann)
ok("a made-up time is ignored", when == "t", when)

# Photo files
ok("someone else's photo is refused", sql(f"insert into posts (photo_key, check_by) values ('{bob}/9.jpg', 'ai')", ann).startswith("ERR"))
used = own(f"select photo_key from posts where id = '{p}'")
ok("a posted photo's file can't be swapped", sql(f"insert into storage.objects (bucket_id, name) values ('photos', '{used}')", ann).startswith("ERR new row"))
ok("a new file is fine", sql(f"insert into storage.objects (bucket_id, name) values ('photos', '{ann}/new.jpg')", ann) == "")

# Likes, comments, blocks
sql(f"insert into reactions (post_id, emoji) values ('{p}', '🔥'), ('{p}', '👏')", bob)
cm = sql(f"insert into comments (post_id, body) values ('{p}', 'nice') returning id", bob)
r = feed(bob)[0]
ok("likes count people, not taps", r[3:6] == ["1", "t", "1"], r)
ok("the word filter covers the road name", "words we don" in post(ann, "ai", ", road_name", ", 'nudes'"))
ok("the poster can delete a comment on their photo", sql(f"delete from comments where id = '{cm}' returning 1", ann) == "1")
cm = sql(f"insert into comments (post_id, body) values ('{p}', 'nice') returning id", bob)
ok("others can't", sql(f"delete from comments where id = '{cm}' returning 1", cat) == "")
sql(f"insert into blocks (blocker, blocked) values ('{ann}', '{bob}')", ann)
ok("blocked people don't see your photos in the feed", feed(bob) == [])
ok("or comment on them", sql(f"insert into comments (post_id, body) values ('{p}', 'x')", bob).startswith("ERR"))
own("delete from blocks")

# Reports
def report(who, typ, i, why, ip): return sql(f"insert into reports (target_type, target_id, reason) values ('{typ}', '{i}', '{why}')", who, ip=ip)
report(bob, "post", p, "spam", "1.1.1.1")
ok("one spam report doesn't hide", status(p) == "visible/true")
report(cat, "post", p, "nudity", "2.2.2.2")
ok("one nudity report does", status(p) == "hidden/true", status(p))
ok("only admins see the queue", sql("select * from review_queue()", bob) == "ERR admins only" and sql("select review_waiting()", bob) == "0"
   and sql(f"select review_decide('post', '{p}', 'keep')", bob) == "ERR admins only" and sql("select set_feed(false, 1)", bob) == "ERR admins only")
qrow = sql(f"select target_type, handle, reasons, reporters from review_queue() where target_id = '{p}'", boss)
ok("John sees it with the reasons", qrow == "post|ann_1|{nudity,spam}|2", qrow)
sql(f"select review_decide('post', '{p}', 'keep')", boss)
ok("keep brings it back", status(p) == "visible/true" and sql("select review_waiting()", boss) == "0", sql("select * from review_queue()", boss))
report(dan, "post", p, "nudity", "3.3.3.3")
ok("a kept photo isn't hidden again by one report", status(p) == "visible/true")
report(bob, "comment", cm, "harassment", "1.1.1.1")
ok("comments show in the queue", sql("select count(*) from review_queue() where target_type = 'comment'", boss) == "1")

hand = post(dan, "person")
ok("no to AI: the AI never gets it", sql(f"select * from claim_photo_check('{hand}')", role="service_role") == "")
ok("and John does", sql(f"select note from review_queue() where target_id = '{hand}'", boss) == "Asked for a person to check it")
sql(f"select review_decide('post', '{hand}', 'keep')", boss)
ok("his keep posts it", status(hand) == "visible/true")

copy = post(cat); check(copy, "allow", "'aaa'")
keys = sql(f"select review_decide('post', '{p}', 'remove')", boss)
ok("remove also takes exact copies", own(f"select count(*) from posts where id in ('{p}', '{copy}')") == "0" and keys.count(".jpg") == 2, keys)
again = post(bob)
ok("and a new copy is refused", check(again, "allow", "'aaa'")[1] == "block", status(again))

bad = post(cat); check(bad, "illegal")
key = own(f"select photo_key from posts where id = '{bad}'")
own(f"insert into storage.objects (bucket_id, name) values ('photos', '{key}')")
sql(f"delete from storage.objects where name = '{key}'", cat)
sql(f"delete from storage.objects where name = '{key}'", boss)
ok("a photo held for a legal report can't be deleted", own(f"select count(*) from storage.objects where name = '{key}'") == "1")
row = sql(f"select illegal, coalesce(photo_key, 'none') from review_queue() where target_id = '{bad}'", boss)
ok("John is told, without the photo", row == "t|none", row)
ok("it can't be kept", "can't be kept" in sql(f"select review_decide('post', '{bad}', 'keep')", boss))
sql(f"select review_reported('{bad}')", boss)
ok("reported ones leave the list", sql(f"select count(*) from review_queue() where target_id = '{bad}'", boss) == "0")
ok("banning works and leaves the held file", sql(f"select review_decide('post', '{bad}', 'ban')", boss) == "{}")
ok("a banned account can't post or comment", "can't post" in post(cat) and "can't post" in sql(f"insert into comments (post_id, body) values ('{hand}', 'x')", cat))
ok("an admin can't be banned", "admin account" in sql(f"select review_decide('post', '{post(boss)}', 'ban')", boss))

# Paging, scenes, off switch, daily cap
for i in range(12):
    own(f"insert into posts (author, photo_key, check_by, scene, status, checked_at) values ('{dan}', '{dan}/m{i}.jpg', 'ai', 'jdm', 'visible', now())")
page = sql("select created_at from feed(null, 'jdm')", bob).splitlines()
ok("ten at a time, newest first", len(page) == 10 and page == sorted(page, reverse=True))
ok("then the rest", len(sql(f"select id from feed('{page[-1]}', 'jdm')", bob).splitlines()) == 2)
ok("one person's photos", {r[1] for r in feed(bob, f"null, null, '{dan}'")} == {"dan_1"})
sql("select set_feed(true, 0)", boss)
own("delete from feed_use")
ok("the daily cap stops it", "back tomorrow" in sql("select * from feed()", bob))
ok("but not for John", len(feed(boss)) == 10)
sql("select set_feed(false, 40)", boss)
ok("the off switch works", "off right now" in sql("select * from feed()", bob))
ok("signed out gets nothing", sql("select * from feed()", role="anon").startswith("ERR permission"))
ok("private tables are closed", all(sql(f"select * from {t}", bob).startswith("ERR permission")
   for t in ("photo_checks", "photo_holds", "bans", "review_log", "removed_photos", "feed_use")))
own(f"delete from auth.users where id = '{dan}'")
ok("deleting an account takes its posts", own(f"select count(*) from posts where author = '{dan}'") == "0")
own(f"insert into reports (reporter, target_type, target_id, reason) values ('{bob}', 'profile', '{ann}', 'spam')")
ok("John gets one email, not one per report", [sql("select review_mail_due()", role="service_role") for _ in range(2)] == ["t", "f"])
print("FAILED" if fails else "ALL OK", fails or "")
sys.exit(bool(fails))
