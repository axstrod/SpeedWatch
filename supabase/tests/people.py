#!/usr/bin/env python3
"""Checks migration 0025. Run it with: supabase/tests/scratch.sh people.py"""
import json, os, shlex, subprocess, sys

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


def page(who, u): return json.loads(sql(f"select person_page('{u}')", who) or "null")
def ask(a, b): return sql(f"select ask_friend('{b}')", a)
def say(a, b, t="hi"): return sql(f"select send_message('{t}', '{b}')", a)
def chat(a, b): return sql(f"select body from read_messages('{b}')", a).splitlines()


ann, bob, cat, dan, eve, boss = (user(h) for h in ("ann_1", "bob_1", "cat_1", "dan_1", "eve_1", "john_x"))
own(f"insert into admins values ('{boss}'); update app_settings set value = '1000' where key = 'feed_pages_per_day'")
nobody = own("insert into auth.users default values returning id")

# Nothing is reachable around the functions
for t in ("people", "friends", "messages", "message_reads", "shared_drives", "talk_comments", "talk_likes"):
    ok(f"{t} can't be read directly", "permission denied" in sql(f"select * from {t}", ann))
ok("signed-out visitors get nothing", "permission denied" in sql("select * from inbox()", role="anon") and "permission denied" in sql("select person_page(null, 'ann_1')", role="anon"))

# Friends
ok("strangers can't message", "only message friends" in say(ann, bob))
ok("no handle, no asking", "pick a handle" in ask(nobody, bob))
ok("asking works", ask(ann, bob) == "asked" and page(ann, bob)["state"] == "asked" and page(bob, ann)["state"] == "asked_you")
ok("not friends until the answer", "only message friends" in say(ann, bob) and "only message friends" in say(bob, ann))
ok("you can't accept your own request", sql(f"select answer_friend('{bob}', true)", ann) == "" and page(ann, bob)["state"] == "asked")
ok("the request is counted", json.loads(sql("select people_waiting()", bob))["requests"] == 1)
sql(f"select answer_friend('{ann}', false)", bob)
ok("a no looks like waiting", page(ann, bob)["state"] == "asked" and ask(ann, bob) == "asked" and page(bob, ann)["state"] == "none")
sql(f"select remove_friend('{bob}')", ann)
ok("and can't be reset by taking it back", page(ann, bob)["state"] == "asked" and own("select status from friends") == "declined")
ok("the one who said no can ask later", ask(bob, ann) == "asked" and page(ann, bob)["state"] == "asked_you")
ok("asking back makes you friends", ask(ann, bob) == "friends" and page(bob, ann)["friends"] == 1)
ok("friends are listed", sql("select handle, state from my_friends()", ann) == "bob_1|friends")

# Messages
ok("friends can message", len(say(ann, bob, "one")) == 36 and len(say(bob, ann, "two")) == 36)
ok("both see it, newest first", chat(ann, bob) == ["two", "one"] and chat(bob, ann) == ["two", "one"])
ok("nobody else does", chat(cat, ann) == [] and chat(cat, bob) == [])
say(ann, bob, "three")
ok("unread is counted", json.loads(sql("select people_waiting()", bob))["messages"] == 1 and sql("select handle, body, mine, unread from inbox()", bob) == "ann_1|three|f|1", sql("select * from inbox()", bob))
chat(bob, ann)
ok("reading clears it", json.loads(sql("select people_waiting()", bob))["messages"] == 0)
ok("the word filter covers messages", "words we don" in say(ann, bob, "kill yourself"))
ok("empty messages are refused", say(ann, bob, " ").startswith("ERR"))
m = say(bob, ann, "nasty")
ok("you can't unsend someone else's", sql(f"select delete_message('{m}')", ann) == "" and chat(ann, bob)[0] == "nasty")
sql(f"insert into reports (target_type, target_id, reason) values ('message', '{m}', 'harassment')", ann)
sql(f"select delete_message('{m}')", bob)
ok("a reported message is gone from the chat", chat(ann, bob)[0] == "three")
q = sql("select target_type, handle, body, status from review_queue()", boss)
ok("but John can still read it", q == "message|bob_1|nasty|hidden", q)
sql(f"select review_decide('message', '{m}', 'remove')", boss)
ok("and remove it", own(f"select count(*) from messages where id = '{m}'") == "0" and sql("select review_waiting()", boss) == "0")

# Blocks
sql(f"insert into blocks (blocker, blocked) values ('{bob}', '{ann}')", bob)
ok("blocking ends it", "only message friends" in say(ann, bob) and chat(ann, bob) == [] and sql("select * from inbox()", ann) == "" and sql("select * from my_friends()", ann) == "")
ok("the blocked person sees no profile", page(ann, bob) is None and sql("select * from find_people('bob')", ann) == "")
ok("the blocker sees who to unblock", page(bob, ann)["state"] == "blocked" and "car" not in page(bob, ann))
ok("no asking across a block", "can't add" in ask(ann, bob))
own("delete from blocks")

# Closed to strangers (people under 18)
sql("select set_person(p_requests_from => 'known')", eve)
ok("strangers can't ask", "aren't taking" in ask(dan, eve) and page(dan, eve)["can_ask"] is False)
ok("search needs the whole handle", sql("select * from find_people('ev')", dan) == "" and sql("select handle from find_people('@EVE_1')", dan) == "eve_1")
club = json.loads(sql("select to_jsonb(create_club('Friends'))", dan))
sql(f"select join_club('{club['invite_code']}')", eve)
ok("someone from the same club can", ask(dan, eve) == "asked")
ask(cat, bob)
sql("select set_person(p_requests_from => 'nobody')", bob)
ok("turning requests off clears the waiting ones", page(bob, cat)["state"] == "none")
ok("they can still ask others", ask(eve, ann) == "asked")

# Convoy chat
v = json.loads(sql("select to_jsonb(start_convoy('Run'))", ann))
sql(f"select join_convoy('{v['code']}')", bob); sql(f"select join_convoy('{v['code']}')", cat)
ok("people in it can talk", len(sql(f"select send_message('gas stop', p_convoy => '{v['id']}')", bob)) == 36
   and sql(f"select handle, body from read_messages(p_convoy => '{v['id']}')", cat) == "bob_1|gas stop")
ok("others can't read or write", "ended" in sql(f"select * from read_messages(p_convoy => '{v['id']}')", dan) and "ended" in sql(f"select send_message('x', p_convoy => '{v['id']}')", dan))
sql(f"insert into blocks (blocker, blocked) values ('{cat}', '{bob}')", cat)
ok("blocks hold inside a convoy", sql(f"select body from read_messages(p_convoy => '{v['id']}')", cat) == "")
own("delete from blocks")
sql(f"select leave_convoy('{v['id']}')", ann)
ok("the chat closes with the convoy", "ended" in sql(f"select * from read_messages(p_convoy => '{v['id']}')", bob))
own(f"update convoys set ended_at = now() - interval '31 days' where id = '{v['id']}'")
w = json.loads(sql("select to_jsonb(start_convoy('Two'))", ann))
sql(f"select send_message('new', p_convoy => '{w['id']}')", ann)
ok("old convoy chats are deleted", own("select string_agg(body, ',') from messages where convoy_id is not null") == "new")

# Posted roads
LINE = "[[37.1,-121.9],[37.2,-121.9],[37.3,-121.8]]"
def share(who, n, extra="", title="Hicks Road"):
    return sql(f"select share_drive('00000000-0000-0000-0000-{n:012d}', '{title}', '{LINE}', 12.3, current_date{extra})", who)
SPEED = ", p_speeds => '[30,44.5,38]', p_top => 47, p_seconds => 1500"
d1 = share(dan, 1, SPEED)
ok("everyone sees a posted road with its speeds", sql("select title, miles, speeds, top_mph, seconds from drives()", ann) == "Hicks Road|12.3|[30, 44.5, 38]|47|1500", sql("select * from drives()", ann))
ok("the phone's own id stays private", sql("select local_id is null from drives()", ann) == "t" and sql("select local_id is null from drives()", dan) == "f")
d1 = share(dan, 1)
ok("posting again without speed replaces it", sql("select count(*), max(top_mph), count(speeds), max(seconds) from drives()", ann) == "1||0|", sql("select * from drives()", ann))
ok("time alone would give the speed away, so it's refused", share(dan, 2, ", p_seconds => 900").startswith("ERR"))
ok("speeds must match the line", "can't be posted" in share(dan, 2, ", p_speeds => '[30]', p_top => 47, p_seconds => 1500")
   and "can't be posted" in share(dan, 2, ", p_speeds => '[30,900,1]', p_top => 47, p_seconds => 1500"))
ok("nonsense lines are refused", sql("select share_drive(gen_random_uuid(), 'xx', '[[1,2]]', 1, current_date)", dan).startswith("ERR"))
d3 = share(dan, 3, ", p_audience => 'friends'", "Secret road")
ok("friends-only stays with friends", d3 not in sql("select id from drives()", ann) and page(ann, dan)["roads"] == 1)
sql(f"select answer_friend('{dan}', true)", eve)
ok("friends see it", d3 in sql(f"select id from drives('{dan}')", eve) and page(eve, dan)["roads"] == 2)
ok("likes and comments follow who can see it", "isn't there" in sql(f"select say('drive:{d3}', 'hi')", ann) and len(sql(f"select say('drive:{d3}', 'hi')", eve)) == 36)
ok("only the poster deletes it", sql(f"select delete_drive('{d3}')", eve) == "" and own(f"select count(*) from shared_drives where id = '{d3}'") == "1")
sql(f"select delete_drive('{d3}')", dan)
ok("its comments go too", own("select count(*) from talk_comments") == "0")

# Meets
ev = sql("insert into meet_events (title, place, lat, lng, starts_at) values ('JDM night', 'Lot', 37, -121, now() + interval '1 day') returning id", ann)
ok("comments on a meet", len(sql(f"select say('event:{ev}', 'see you there')", bob)) == 36 and sql(f"select handle, body from talk('event:{ev}')", cat) == "bob_1|see you there")
ok("and on a regular spot", len(sql("select say('meet:alices', 'full today')", bob)) == 36 and "isn't there" in sql("select say('meet:nowhere', 'x')", bob))
sql(f"select like_ref('event:{ev}', true)", bob); sql(f"select like_ref('event:{ev}', true)", bob); sql(f"select like_ref('event:{ev}', true)", cat)
ok("likes count people", sql(f"select likes, liked, comments, photos from talk_counts(array['event:{ev}', 'meet:nowhere'])", bob) == "2|t|1|0")
ok("you can see who", sorted(sql(f"select handle from likers('event:{ev}')", ann).splitlines()) == ["bob_1", "cat_1"])
sql(f"select like_ref('event:{ev}', false)", cat)
c = sql(f"select id from talk('event:{ev}')", ann)
sql(f"select unsay('{c}')", cat)
ok("others can't delete a comment", sql(f"select count(*) from talk('event:{ev}')", ann) == "1")
sql(f"select unsay('{c}')", ann)
ok("whoever posted the meet can", sql(f"select count(*) from talk('event:{ev}')", ann) == "0")
p = sql(f"insert into posts (photo_key, check_by, meet_ref, meet_name) values ('{bob}/1.jpg', 'ai', 'event:{ev}', 'JDM night') returning id", bob)
ok("a photo from a made-up meet is refused", sql(f"insert into posts (photo_key, check_by, meet_ref) values ('{bob}/2.jpg', 'ai', 'meet:nowhere')", bob).startswith("ERR"))
ok("a photo isn't a face until it's checked", "pick one of your own" in sql(f"select set_person(p_avatar => '{p}')", bob))
sql(f"select * from claim_photo_check('{p}'); select finish_photo_check('{p}', 'allow', '', null)", role="service_role")
ok("photos from a meet", sql(f"select handle, meet_name from feed(p_meet => 'event:{ev}')", ann) == "bob_1|JDM night" and sql(f"select photos from talk_counts(array['event:{ev}'])", ann) == "1")
sql(f"insert into reactions (post_id, emoji) values ('{p}', '🔥')", cat)
ok("who liked a photo", sql(f"select handle from likers('post:{p}')", ann) == "cat_1")

# Profile
ok("someone else's photo can't be yours", "pick one of your own" in sql(f"select set_person(p_avatar => '{p}')", ann))
sql(f"select set_person(p_bio => 'NA6 and hill roads', p_avatar => '{p}')", bob)
g = page(ann, bob)
ok("the profile shows it", g["bio"] == "NA6 and hill roads" and g["avatar"] == f"{bob}/1.jpg" and g["photos"] == 1 and g["requests_from"] is None, g)
ok("upcoming meets show on the profile", page(bob, ann)["meets"][0]["title"] == "JDM night")
ok("by handle too", json.loads(sql("select person_page(null, 'bob_1')", ann))["id"] == bob)
sql(f"insert into reports (target_type, target_id, reason) values ('profile', '{cat}', 'spam')", ann)
ok("a reported profile reaches John, even with no bio", sql("select target_type, handle from review_queue()", boss) == "profile|cat_1", sql("select * from review_queue()", boss))
sql(f"select review_decide('profile', '{cat}', 'keep')", boss)

# 3 reports on 2 networks
for who, ip in ((ann, "1.1.1.1"), (bob, "1.1.1.1"), (cat, "2.2.2.2")):
    before = own(f"select status from shared_drives where id = '{d1}'")
    r = sql(f"insert into reports (target_type, target_id, reason) values ('drive', '{d1}', 'doxxing')", who, ip=ip)
ok("three reports hide a road until John decides", before == "visible" and own(f"select status from shared_drives where id = '{d1}'") == "hidden" and sql("select count(*) from drives()", ann) == "0")
sql(f"select review_decide('drive', '{d1}', 'keep')", boss)
ok("keep brings it back", sql("select count(*) from drives()", ann) == "1")

# Bans
sql(f"select review_decide('drive', '{d1}', 'ban')", boss)
ok("a banned person is gone", page(ann, dan) is None and sql("select handle from my_friends()", eve) == "ann_1" and sql("select * from find_people('dan')", ann) == "", sql("select handle from my_friends()", eve))
ok("and can't post, ask or write", all("community rules" in x for x in (share(dan, 9), ask(dan, cat), sql("select say('meet:alices', 'x')", dan))))
ok("deleting an account takes everything", sql("select delete_my_account()", bob) == "" and own(f"select (select count(*) from messages where author = '{bob}' or to_user = '{bob}') + (select count(*) from friends where '{bob}' in (a, b)) + (select count(*) from people where id = '{bob}')") == "0", sql("select delete_my_account()", bob))
ok("the migration can run twice", subprocess.run(PSQL + ["-f", os.path.join(os.path.dirname(os.path.abspath(__file__)), "../migrations/0025_people.sql")], capture_output=True).returncode == 0)
print("all good" if not fails else f"{fails} failed")
sys.exit(bool(fails))
