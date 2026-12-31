-- CurveCrew backend, migration 0025: people.
--   * A profile page for everyone with a handle: car, a short bio, photos,
--     posted roads. Friends: one asks, the other accepts.
--   * Messages between friends, and a group chat for each running convoy.
--     Text only. John can read a message only after someone reports it.
--   * Posted roads: a drive someone chose to post, with its distance and, when
--     they left it on, the speed along the way and the top speed. The phone
--     cuts off both ends before sending. There is no ranking by speed.
--   * Likes and comments on meets and posted roads, and photos from a meet.
-- Everything here can be reported, and respects blocks both ways and bans.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
-- Only adds things, except feed(), which gains the meet a photo is from (no
-- released app uses it yet). Needs 0024.

-- ---------------------------------------------------------------- people
-- What goes on a profile besides the handle and car. Kept apart so review
-- works on it like on a post: "author" is the person, "body" is the bio.
create table if not exists public.people (
  id uuid primary key references public.profiles (id) on delete cascade,
  author uuid generated always as (id) stored,
  body text check (char_length(body) <= 160),
  avatar_post uuid references public.posts (id) on delete set null,
  -- Who may ask to be friends. The app sets 'known' for people under 18: only
  -- people in a club or convoy with them can ask, and search doesn't list them.
  requests_from text not null default 'everyone' check (requests_from in ('everyone', 'known', 'nobody')),
  status public.mod_status not null default 'visible',
  created_at timestamptz not null default now()
);

-- One row per pair, a < b.
create table if not exists public.friends (
  a uuid not null references public.profiles (id) on delete cascade,
  b uuid not null references public.profiles (id) on delete cascade,
  asked_by uuid not null,
  status text not null default 'asked' check (status in ('asked', 'friends', 'declined')),
  created_at timestamptz not null default now(),
  since timestamptz,
  primary key (a, b), check (a < b), check (asked_by in (a, b))
);
create index if not exists friends_b on public.friends (b);
create index if not exists friends_asked on public.friends (asked_by, created_at desc);

create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  author uuid not null references public.profiles (id) on delete cascade,
  to_user uuid references public.profiles (id) on delete cascade,
  convoy_id uuid references public.convoys (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  status public.mod_status not null default 'visible',
  created_at timestamptz not null default clock_timestamp(),
  check ((to_user is null) <> (convoy_id is null)), check (to_user <> author)
);
create index if not exists messages_pair on public.messages (least(author, to_user), greatest(author, to_user), created_at desc) where to_user is not null;
create index if not exists messages_convoy on public.messages (convoy_id, created_at desc) where convoy_id is not null;
create index if not exists messages_to on public.messages (to_user, created_at desc);
create index if not exists messages_poster_time on public.messages (author, created_at desc);

-- chat is the other person's id or the convoy's id.
create table if not exists public.message_reads (
  user_id uuid not null references public.profiles (id) on delete cascade,
  chat uuid not null,
  read_at timestamptz not null default now(),
  primary key (user_id, chat)
);

create table if not exists public.shared_drives (
  id uuid primary key default gen_random_uuid(),
  author uuid not null references public.profiles (id) on delete cascade,
  local_id uuid not null,
  title text not null check (char_length(btrim(title)) between 2 and 80),
  road_id text check (char_length(road_id) <= 80),
  kind text not null default 'car' check (kind in ('car', 'motorcycle', 'bicycle')),
  car text check (char_length(car) <= 60),
  miles numeric(6,1) not null check (miles between 0.1 and 2000),
  driven_on date not null,
  line jsonb not null,
  -- All three or none: time and distance together give away the speed.
  speeds jsonb,                 -- mph at each point of the line
  top_mph int check (top_mph between 0 and 200),
  seconds int check (seconds between 1 and 172800),
  smooth numeric(4,1) check (smooth between 0 and 100),
  audience text not null default 'everyone' check (audience in ('everyone', 'friends')),
  status public.mod_status not null default 'visible',
  created_at timestamptz not null default clock_timestamp(),
  unique (author, local_id),
  check ((speeds is null) = (top_mph is null) and (speeds is null) = (seconds is null))
);
create index if not exists shared_drives_recent on public.shared_drives (created_at desc) where status = 'visible';
create index if not exists shared_drives_author on public.shared_drives (author, created_at desc);

-- Likes and comments on things that aren't photos. ref is 'event:<uuid>' (a
-- posted meet), 'meet:<id>' (a regular spot) or 'drive:<uuid>'.
create table if not exists public.talk_comments (
  id uuid primary key default gen_random_uuid(),
  ref text not null check (ref ~ '^(event|meet|drive):.{1,80}$'),
  author uuid not null references public.profiles (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  status public.mod_status not null default 'visible',
  created_at timestamptz not null default clock_timestamp()
);
create index if not exists talk_comments_ref on public.talk_comments (ref, created_at);
create index if not exists talk_comments_poster_time on public.talk_comments (author, created_at desc);
create table if not exists public.talk_likes (
  ref text not null check (ref ~ '^(event|meet|drive):.{1,80}$'),
  user_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (ref, user_id)
);
create index if not exists talk_likes_poster_time on public.talk_likes (user_id, created_at desc);

-- The meet a photo is from.
alter table public.posts add column if not exists meet_ref text check (meet_ref ~ '^(event|meet):.{1,80}$');
alter table public.posts add column if not exists meet_name text check (char_length(meet_name) <= 80);

-- No policies on any of these: people reach them only through the functions below.
do $$
declare t text;
begin
  foreach t in array array['people', 'friends', 'messages', 'message_reads', 'shared_drives', 'talk_comments', 'talk_likes'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
  -- Bans (0024), posting limits (0011) and the word filter (0017).
  foreach t in array array['people', 'friends', 'messages', 'shared_drives', 'talk_comments', 'talk_likes'] loop
    execute format('drop trigger if exists %I on public.%I', 'a_' || t || '_banned', t);
    execute format('create trigger %I before insert on public.%I for each row execute function public.refuse_banned()', 'a_' || t || '_banned', t);
  end loop;
end $$;
drop trigger if exists friends_posting_limit on public.friends;
create trigger friends_posting_limit before insert on public.friends
  for each row execute function public.posting_limit('asked_by', '40', '1 day');
drop trigger if exists messages_posting_limit on public.messages;
create trigger messages_posting_limit before insert on public.messages
  for each row execute function public.posting_limit('author', '300', '1 hour');
drop trigger if exists shared_drives_posting_limit on public.shared_drives;
create trigger shared_drives_posting_limit before insert on public.shared_drives
  for each row execute function public.posting_limit('author', '20', '1 day');
drop trigger if exists talk_comments_posting_limit on public.talk_comments;
create trigger talk_comments_posting_limit before insert on public.talk_comments
  for each row execute function public.posting_limit('author', '60', '1 hour');
drop trigger if exists talk_likes_posting_limit on public.talk_likes;
create trigger talk_likes_posting_limit before insert on public.talk_likes
  for each row execute function public.posting_limit('user_id', '200', '1 hour');
drop trigger if exists people_content_filter on public.people;
create trigger people_content_filter before insert or update of body on public.people
  for each row execute function public.content_filter('body');
drop trigger if exists messages_content_filter on public.messages;
create trigger messages_content_filter before insert on public.messages
  for each row execute function public.content_filter('body');
drop trigger if exists shared_drives_content_filter on public.shared_drives;
create trigger shared_drives_content_filter before insert or update of title, car on public.shared_drives
  for each row execute function public.content_filter('title', 'car');
drop trigger if exists talk_comments_content_filter on public.talk_comments;
create trigger talk_comments_content_filter before insert on public.talk_comments
  for each row execute function public.content_filter('body');

-- ---------------------------------------------------------------- helpers
create or replace function public.has_handle() returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
end $$;

create or replace function public.are_friends(p_other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from friends where a = least(auth.uid(), p_other) and b = greatest(auth.uid(), p_other) and status = 'friends')
$$;

-- In a club or a convoy together.
create or replace function public.knows(p_other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.shares_club(p_other) or exists (
    select 1 from convoy_members x join convoy_members y on x.convoy_id = y.convoy_id
    where x.user_id = auth.uid() and y.user_id = p_other)
$$;

-- me, friends, asked (I asked), asked_you, or none. A "no" looks like it's still waiting.
create or replace function public.friend_state(p_other uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when p_other = auth.uid() then 'me' else coalesce((
    select case when f.status = 'friends' then 'friends'
                when f.asked_by = auth.uid() then 'asked'
                when f.status = 'asked' then 'asked_you' else 'none' end
    from friends f where f.a = least(auth.uid(), p_other) and f.b = greatest(auth.uid(), p_other)), 'none') end
$$;

-- The small version of the photo they picked, while others can see that photo.
create or replace function public.avatar_key(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce(p.thumb_key, p.photo_key) from people x join posts p on p.id = x.avatar_post
  where x.id = p_user and x.status = 'visible' and p.status = 'visible' and p.checked_at is not null and p.author = p_user
$$;

create or replace function public.can_see_drive(d public.shared_drives) returns boolean
language sql stable security definer set search_path = public as $$
  select d.author = auth.uid() or (d.status = 'visible' and not public.block_between(d.author)
                                   and (d.audience = 'everyone' or public.are_friends(d.author)))
$$;

create or replace function public.can_see_ref(p_ref text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare k text := split_part(p_ref, ':', 1); v text := substr(p_ref, strpos(p_ref, ':') + 1);
begin
  if auth.uid() is null then return false; end if;
  if k = 'meet' then return exists (select 1 from meets where id = v); end if;
  if v !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then return false; end if;
  if k = 'event' then
    return exists (select 1 from meet_events e where e.id = v::uuid
                   and (e.author = auth.uid() or (e.status = 'visible' and not public.block_between(e.author))));
  end if;
  return k = 'drive' and exists (select 1 from shared_drives d where d.id = v::uuid and public.can_see_drive(d));
end $$;

-- ---------------------------------------------------------------- profile
-- Leave out what stays the same. An empty bio clears it.
create or replace function public.set_person(p_bio text default null, p_avatar uuid default null, p_no_avatar boolean default false,
                                             p_requests_from text default null) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  perform public.has_handle();
  if p_avatar is not null and not exists (select 1 from posts where id = p_avatar and author = me and status = 'visible' and checked_at is not null) then
    raise exception 'pick one of your own photos that others can see';
  end if;
  insert into people (id) values (me) on conflict do nothing;
  update people set
    body = case when p_bio is null then body else nullif(btrim(p_bio), '') end,
    avatar_post = case when p_no_avatar then null else coalesce(p_avatar, avatar_post) end,
    requests_from = coalesce(p_requests_from, requests_from)
  where id = me;
  -- Turning strangers away also clears the ones already waiting.
  if p_requests_from = 'known' then
    delete from friends f where me in (f.a, f.b) and f.status = 'asked' and f.asked_by <> me and not public.knows(f.asked_by);
  elsif p_requests_from = 'nobody' then
    delete from friends f where me in (f.a, f.b) and f.status = 'asked' and f.asked_by <> me;
  end if;
end $$;

-- One person, by id or handle. Null when there's nobody to show (they blocked
-- you, or no such handle). When you blocked them, only what unblocking needs.
create or replace function public.person_page(p_user uuid default null, p_handle text default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare p profiles; x people; st text;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into p from profiles where id = p_user or (p_user is null and handle = p_handle) limit 1;
  if p.id is null then return null; end if;
  if exists (select 1 from blocks where blocker = auth.uid() and blocked = p.id) then
    return jsonb_build_object('id', p.id, 'handle', p.handle, 'state', 'blocked');
  end if;
  if public.block_between(p.id) or (p.id <> auth.uid() and exists (select 1 from bans where user_id = p.id)) then return null; end if;
  select * into x from people where id = p.id;
  st := public.friend_state(p.id);
  return jsonb_build_object(
    'id', p.id, 'handle', p.handle, 'car', p.car, 'state', st,
    'bio', case when x.status = 'visible' or p.id = auth.uid() then x.body end,
    'avatar', public.avatar_key(p.id),
    'requests_from', case when p.id = auth.uid() then coalesce(x.requests_from, 'everyone') end,
    'can_ask', st = 'asked_you' or (st = 'none' and (coalesce(x.requests_from, 'everyone') = 'everyone' or (x.requests_from = 'known' and public.knows(p.id)))),
    'friends', (select count(*) from friends f where p.id in (f.a, f.b) and f.status = 'friends'),
    'photos', (select count(*) from posts o where o.author = p.id and o.status = 'visible' and o.checked_at is not null),
    'roads', (select count(*) from shared_drives d where d.author = p.id and public.can_see_drive(d)),
    'meets', (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'place', e.place, 'starts_at', e.starts_at) order by e.starts_at), '[]')
              from meet_events e where e.author = p.id and e.status = 'visible' and coalesce(e.ends_at, e.starts_at + interval '4 hours') > now()));
end $$;

-- People whose handle starts with this. Someone who turned strangers away
-- shows up only when the whole handle is typed.
create or replace function public.find_people(p_text text)
returns table (id uuid, handle text, car text, avatar text, state text)
language sql stable security definer set search_path = public as $$
  select p.id, p.handle, p.car, public.avatar_key(p.id), public.friend_state(p.id)
  from profiles p left join people x on x.id = p.id
  where auth.uid() is not null and p.id <> auth.uid() and char_length(btrim(p_text, ' @')) >= 2
    and lower(p.handle) like replace(lower(btrim(p_text, ' @')), '_', '\_') || '%'
    and (coalesce(x.requests_from, 'everyone') = 'everyone' or lower(p.handle) = lower(btrim(p_text, ' @')))
    and not public.block_between(p.id) and not exists (select 1 from bans where user_id = p.id)
  order by char_length(p.handle), p.handle limit 20
$$;

-- ---------------------------------------------------------------- friends
create or replace function public.ask_friend(p_user uuid) returns text
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); f friends; r text;
begin
  perform public.has_handle();
  if p_user is null or p_user = me then raise exception 'that''s you'; end if;
  if not exists (select 1 from profiles where id = p_user) or public.block_between(p_user) then raise exception 'you can''t add this person'; end if;
  perform pg_advisory_xact_lock(hashtext('friends:' || least(me, p_user)::text || greatest(me, p_user)::text));
  select * into f from friends where a = least(me, p_user) and b = greatest(me, p_user);
  if f.status = 'friends' then return 'friends'; end if;
  if f.asked_by = me then return 'asked'; end if;               -- waiting, or they said no
  if f.status = 'asked' then                                    -- they asked first
    update friends set status = 'friends', since = now() where a = f.a and b = f.b;
    return 'friends';
  end if;
  select requests_from into r from people where id = p_user;
  if r = 'nobody' or (r = 'known' and not public.knows(p_user)) then raise exception 'they aren''t taking friend requests'; end if;
  delete from friends where a = least(me, p_user) and b = greatest(me, p_user);   -- I said no once and changed my mind
  insert into friends (a, b, asked_by) values (least(me, p_user), greatest(me, p_user), me);
  return 'asked';
end $$;

create or replace function public.answer_friend(p_user uuid, p_yes boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.has_handle();
  update friends set status = case when p_yes then 'friends' else 'declined' end, since = case when p_yes then now() end
  where a = least(auth.uid(), p_user) and b = greatest(auth.uid(), p_user) and status = 'asked' and asked_by = p_user;
end $$;

-- Ends a friendship, or takes back a request. A "no" someone gave you stays.
create or replace function public.remove_friend(p_user uuid) returns void
language sql security definer set search_path = public as $$
  delete from friends where a = least(auth.uid(), p_user) and b = greatest(auth.uid(), p_user)
    and (status = 'friends' or (status = 'asked' and asked_by = auth.uid()))
$$;

create or replace function public.my_friends()
returns table (id uuid, handle text, car text, avatar text, state text)
language sql stable security definer set search_path = public as $$
  select p.id, p.handle, p.car, public.avatar_key(p.id), public.friend_state(p.id)
  from friends f join profiles p on p.id = case when f.a = auth.uid() then f.b else f.a end
  where auth.uid() in (f.a, f.b) and public.friend_state(p.id) <> 'none'
  order by lower(p.handle)
$$;

-- Blocking ends the friendship.
create or replace function public.unfriend_on_block() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from friends where a = least(new.blocker, new.blocked) and b = greatest(new.blocker, new.blocked);
  return null;
end $$;
drop trigger if exists blocks_unfriend on public.blocks;
create trigger blocks_unfriend after insert on public.blocks for each row execute function public.unfriend_on_block();

-- ---------------------------------------------------------------- messages
create or replace function public.convoy_running(p_convoy uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.in_convoy(p_convoy) and exists (select 1 from convoys where id = p_convoy and ended_at is null)
$$;

create or replace function public.send_message(p_body text, p_to uuid default null, p_convoy uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  perform public.has_handle();
  if (p_to is null) = (p_convoy is null) then raise exception 'choose who it''s for'; end if;
  if p_to is not null and (public.block_between(p_to) or not public.are_friends(p_to)) then raise exception 'you can only message friends'; end if;
  if p_convoy is not null and not public.convoy_running(p_convoy) then raise exception 'this convoy has ended'; end if;
  insert into messages (author, to_user, convoy_id, body) values (auth.uid(), p_to, p_convoy, btrim(p_body)) returning id into new_id;
  if p_convoy is not null then
    -- Old convoy chats, unless a report still needs them.
    delete from messages m using convoys v where m.convoy_id = v.id and v.ended_at < now() - interval '30 days'
      and not exists (select 1 from reports r where r.target_type = 'message' and r.target_id = m.id);
  end if;
  return new_id;
end $$;

-- 50 messages of one chat, newest first, and marks it read.
create or replace function public.read_messages(p_with uuid default null, p_convoy uuid default null, p_before timestamptz default null)
returns table (id uuid, author uuid, handle text, body text, created_at timestamptz)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'not signed in'; end if;
  if (p_with is null) = (p_convoy is null) then raise exception 'choose a chat'; end if;
  if p_with is not null and public.block_between(p_with) then return; end if;
  if p_convoy is not null and not public.convoy_running(p_convoy) then raise exception 'this convoy has ended'; end if;
  if exists (select 1 from profiles where id = me) then
    insert into message_reads (user_id, chat, read_at) values (me, coalesce(p_with, p_convoy), clock_timestamp())
      on conflict (user_id, chat) do update set read_at = excluded.read_at;
  end if;
  return query
    select m.id, m.author, p.handle, m.body, m.created_at from messages m join profiles p on p.id = m.author
    where (case when p_convoy is not null then m.convoy_id = p_convoy and not public.block_between(m.author)
                else m.to_user is not null and least(m.author, m.to_user) = least(me, p_with) and greatest(m.author, m.to_user) = greatest(me, p_with) end)
      and m.status = 'visible' and (p_before is null or m.created_at < p_before)
    order by m.created_at desc limit 50;
end $$;

-- Every chat with a person, newest first.
create or replace function public.inbox()
returns table (id uuid, handle text, car text, avatar text, body text, mine boolean, created_at timestamptz, unread bigint, friends boolean)
language sql stable security definer set search_path = public as $$
  with mine as (
    select m.*, case when m.author = auth.uid() then m.to_user else m.author end as other from messages m
    where m.to_user is not null and m.status = 'visible' and auth.uid() in (m.author, m.to_user)
  ), last as (select distinct on (other) * from mine order by other, created_at desc)
  select l.other, p.handle, p.car, public.avatar_key(l.other), l.body, l.author = auth.uid(), l.created_at,
         (select count(*) from mine u where u.other = l.other and u.author = l.other
            and u.created_at > coalesce((select r.read_at from message_reads r where r.user_id = auth.uid() and r.chat = l.other), '-infinity')),
         public.are_friends(l.other)
  from last l join profiles p on p.id = l.other
  where not public.block_between(l.other)
  order by l.created_at desc limit 200
$$;

-- Asked once a minute while the app is open: unread messages and friend requests.
create or replace function public.people_waiting() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'messages', (select count(*) from messages m where m.to_user = auth.uid() and m.status = 'visible' and not public.block_between(m.author)
       and m.created_at > coalesce((select r.read_at from message_reads r where r.user_id = auth.uid() and r.chat = m.author), '-infinity')),
    'requests', (select count(*) from friends f where auth.uid() in (f.a, f.b) and f.status = 'asked' and f.asked_by <> auth.uid()))
$$;

-- Unsends it for both. A reported message is only hidden, so John can still read it.
create or replace function public.delete_message(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from reports where target_type = 'message' and target_id = p_id) then
    update messages set status = 'hidden' where id = p_id and author = auth.uid();
  else
    delete from messages where id = p_id and author = auth.uid();
  end if;
end $$;

-- ---------------------------------------------------------------- posted roads
-- Posting the same drive again replaces it. Leave p_top, p_speeds and
-- p_seconds out to post without speed.
create or replace function public.share_drive(p_local_id uuid, p_title text, p_line jsonb, p_miles numeric, p_driven_on date,
                                              p_kind text default 'car', p_car text default null, p_road_id text default null,
                                              p_speeds jsonb default null, p_top int default null, p_seconds int default null,
                                              p_smooth numeric default null, p_audience text default 'everyone') returns uuid
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); new_id uuid;
begin
  perform public.has_handle();
  if not public.valid_points(p_line, 2, 600) then raise exception 'that drive can''t be posted'; end if;
  if p_driven_on not between current_date - 3650 and current_date + 1 then raise exception 'that date can''t be right'; end if;
  if p_speeds is not null then
    if jsonb_typeof(p_speeds) <> 'array' or jsonb_array_length(p_speeds) <> jsonb_array_length(p_line)
       or exists (select 1 from jsonb_array_elements(p_speeds) e where jsonb_typeof(e) <> 'number' or (e #>> '{}')::numeric not between 0 and 200) then
      raise exception 'those speeds can''t be posted';
    end if;
  end if;
  delete from shared_drives where author = me and local_id = p_local_id;
  insert into shared_drives (author, local_id, title, road_id, kind, car, miles, driven_on, line, speeds, top_mph, seconds, smooth, audience)
  values (me, p_local_id, btrim(p_title), p_road_id, p_kind, nullif(btrim(p_car), ''), p_miles, p_driven_on, p_line, p_speeds, p_top, p_seconds, p_smooth, p_audience)
  returning id into new_id;
  return new_id;
end $$;

-- Ten posted roads, newest first: everyone's, or one person's.
create or replace function public.drives(p_user uuid default null, p_before timestamptz default null)
returns table (id uuid, local_id uuid, author uuid, handle text, avatar text, title text, road_id text, kind text, car text, miles numeric,
               driven_on date, line jsonb, speeds jsonb, top_mph int, seconds int, smooth numeric, audience text, status public.mod_status,
               created_at timestamptz, likes bigint, liked boolean, comments bigint)
language sql stable security definer set search_path = public as $$
  select d.id, case when d.author = auth.uid() then d.local_id end, d.author, p.handle, public.avatar_key(d.author), d.title, d.road_id, d.kind, d.car, d.miles,
         d.driven_on, d.line, d.speeds, d.top_mph, d.seconds, d.smooth, d.audience, d.status, d.created_at,
         (select count(*) from talk_likes l where l.ref = 'drive:' || d.id),
         exists (select 1 from talk_likes l where l.ref = 'drive:' || d.id and l.user_id = auth.uid()),
         (select count(*) from talk_comments c where c.ref = 'drive:' || d.id and c.status = 'visible' and not public.block_between(c.author))
  from shared_drives d join profiles p on p.id = d.author
  where auth.uid() is not null and (p_user is null or d.author = p_user) and (p_before is null or d.created_at < p_before) and public.can_see_drive(d)
  order by d.created_at desc limit 10
$$;

create or replace function public.delete_drive(p_id uuid) returns void
language sql security definer set search_path = public as $$
  delete from shared_drives where id = p_id and author = auth.uid()
$$;

-- ---------------------------------------------------------------- likes and comments
-- For each ref: likes, whether you like it, comments, and photos from there.
create or replace function public.talk_counts(p_refs text[])
returns table (ref text, likes bigint, liked boolean, comments bigint, photos bigint)
language sql stable security definer set search_path = public as $$
  select r, (select count(*) from talk_likes l where l.ref = r),
         exists (select 1 from talk_likes l where l.ref = r and l.user_id = auth.uid()),
         (select count(*) from talk_comments c where c.ref = r and c.status = 'visible' and not public.block_between(c.author)),
         (select count(*) from posts p where p.meet_ref = r and p.status = 'visible' and p.checked_at is not null and not public.block_between(p.author))
  from unnest(p_refs[1:100]) r where public.can_see_ref(r)
$$;

create or replace function public.talk(p_ref text)
returns table (id uuid, author uuid, handle text, car text, avatar text, body text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select c.id, c.author, p.handle, p.car, public.avatar_key(c.author), c.body, c.created_at
  from talk_comments c join profiles p on p.id = c.author
  where c.ref = p_ref and public.can_see_ref(p_ref) and (c.status = 'visible' or c.author = auth.uid()) and not public.block_between(c.author)
  order by c.created_at limit 300
$$;

create or replace function public.say(p_ref text, p_body text) returns uuid
language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  perform public.has_handle();
  if not public.can_see_ref(p_ref) then raise exception 'that isn''t there anymore'; end if;
  insert into talk_comments (ref, author, body) values (p_ref, auth.uid(), btrim(p_body)) returning id into new_id;
  return new_id;
end $$;

-- Your own comment, or one on your own meet or road.
create or replace function public.unsay(p_id uuid) returns void
language sql security definer set search_path = public as $$
  delete from talk_comments c where c.id = p_id and (c.author = auth.uid()
    or exists (select 1 from meet_events e where c.ref = 'event:' || e.id and e.author = auth.uid())
    or exists (select 1 from shared_drives d where c.ref = 'drive:' || d.id and d.author = auth.uid()))
$$;

create or replace function public.like_ref(p_ref text, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform public.has_handle();
  if not p_on then delete from talk_likes where ref = p_ref and user_id = auth.uid(); return; end if;
  if not public.can_see_ref(p_ref) then raise exception 'that isn''t there anymore'; end if;
  insert into talk_likes (ref, user_id) values (p_ref, auth.uid()) on conflict do nothing;
end $$;

-- Who liked a photo ('post:<uuid>'), a meet or a road.
create or replace function public.likers(p_ref text)
returns table (id uuid, handle text, car text, avatar text, state text)
language sql stable security definer set search_path = public as $$
  select p.id, p.handle, p.car, public.avatar_key(p.id), public.friend_state(p.id)
  from (select l.user_id, l.created_at from talk_likes l where l.ref = p_ref and public.can_see_ref(p_ref)
        union all
        select r.user_id, min(r.created_at) from reactions r
        where p_ref = 'post:' || r.post_id and public.can_join_post(r.post_id) group by r.user_id) w
  join profiles p on p.id = w.user_id
  where auth.uid() is not null and not public.block_between(p.id)
  order by w.created_at desc limit 200
$$;

create or replace function public.forget_ref() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := tg_argv[0] || ':' || old.id;
begin
  delete from talk_comments where ref = r;
  delete from talk_likes where ref = r;
  return null;
end $$;
drop trigger if exists meet_events_forget on public.meet_events;
create trigger meet_events_forget after delete on public.meet_events for each row execute function public.forget_ref('event');
drop trigger if exists shared_drives_forget on public.shared_drives;
create trigger shared_drives_forget after delete on public.shared_drives for each row execute function public.forget_ref('drive');

-- ---------------------------------------------------------------- photos from a meet
create index if not exists posts_meet on public.posts (meet_ref, created_at desc) where meet_ref is not null;
drop trigger if exists posts_content_filter on public.posts;
create trigger posts_content_filter before insert or update of caption, car, road_name, meet_name on public.posts
  for each row execute function public.content_filter('caption', 'car', 'road_name', 'meet_name');
drop policy if exists "create own pending post" on public.posts;
create policy "create own pending post" on public.posts
  for insert to authenticated
  with check (author = auth.uid() and status = 'pending' and checked_at is null
              and split_part(photo_key, '/', 1) = auth.uid()::text
              and (thumb_key is null or split_part(thumb_key, '/', 1) = auth.uid()::text)
              and (meet_ref is null or public.can_see_ref(meet_ref)));

-- feed() from 0024, plus the meet and the poster's picture. Same cap, off switch and blocks.
drop function if exists public.feed(timestamptz, text, uuid);
create or replace function public.feed(p_before timestamptz default null, p_scene text default null, p_author uuid default null, p_meet text default null)
returns table (id uuid, author uuid, handle text, car text, scene text, spot_id text, road_id text, road_name text,
               caption text, photo_key text, thumb_key text, status public.mod_status, blocked boolean, created_at timestamptz,
               likes bigint, liked boolean, comments bigint, meet_ref text, meet_name text, avatar text)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare used bigint; counts boolean; cap int;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if (select value from app_settings where key = 'feed_on') is distinct from 'true' then
    raise exception 'The feed is off right now.' using hint = 'feed_off';
  end if;
  if not public.is_admin() then
    counts := p_before is not null or not exists (select 1 from feed_use where day = current_date and user_id = auth.uid());
    if counts then
      cap := (select value::int from app_settings where key = 'feed_pages_per_day');
      select coalesce(sum(pages), 0) into used from feed_use where day = current_date;
      if used >= cap then
        raise exception 'The feed has shown all the photos it can today. It''s back tomorrow.' using hint = 'feed_full';
      end if;
      insert into feed_use as f (day, user_id) values (current_date, auth.uid())
        on conflict (day, user_id) do update set pages = f.pages + 1;
      delete from feed_use where day < current_date - 31;
    end if;
  end if;
  return query
    select p.id, p.author, pr.handle, coalesce(p.car, pr.car), p.scene, p.spot_id, p.road_id, p.road_name,
           p.caption, p.photo_key, p.thumb_key, p.status,
           exists (select 1 from photo_checks c where c.post_id = p.id and c.verdict in ('block', 'illegal')), p.created_at,
           (select count(distinct r.user_id) from reactions r where r.post_id = p.id),
           exists (select 1 from reactions r where r.post_id = p.id and r.user_id = auth.uid()),
           (select count(*) from comments c where c.post_id = p.id and c.status = 'visible' and not public.is_blocked(c.author)),
           p.meet_ref, p.meet_name, public.avatar_key(p.author)
    from posts p join profiles pr on pr.id = p.author
    where (p_before is null or p.created_at < p_before)
      and (p_scene is null or p.scene = p_scene)
      and (p_author is null or p.author = p_author)
      and (p_meet is null or p.meet_ref = p_meet)
      and ((p.status = 'visible' and p.checked_at is not null and not public.block_between(p.author))
           or (p.author = auth.uid() and p.check_by is not null))
    order by p.created_at desc limit 10;
end $$;

-- ---------------------------------------------------------------- reports
alter table public.reports drop constraint if exists reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('post', 'comment', 'profile', 'event', 'hazard', 'ride', 'trail_post', 'show', 'spot', 'build', 'course', 'convoy',
                         'message', 'talk_comment', 'drive'));

create or replace function public.review_table(p_type text) returns text
language sql immutable set search_path = public as $$
  select case p_type when 'post' then 'posts' when 'comment' then 'comments' when 'spot' then 'car_spots'
    when 'build' then 'builds' when 'event' then 'meet_events' when 'show' then 'car_shows' when 'ride' then 'bike_rides'
    when 'trail_post' then 'trail_posts' when 'course' then 'courses'
    when 'message' then 'messages' when 'talk_comment' then 'talk_comments' when 'drive' then 'shared_drives' when 'profile' then 'people' end
$$;

-- A reported profile needs a row for John's list, even with no bio. Then the
-- rule from 0012: 3 people on 2 networks, or one admin, hide it.
create or replace function public.report_people() returns trigger
language plpgsql security definer set search_path = public as $$
declare people_n int; networks int;
begin
  if new.target_type = 'profile' then
    insert into people (id) select p.id from profiles p where p.id = new.target_id
      and not exists (select 1 from people where id = new.target_id) and not exists (select 1 from bans where user_id = auth.uid())
      on conflict do nothing;
  end if;
  select count(distinct r.reporter), count(distinct coalesce(r.ip_hash, r.reporter::text)) into people_n, networks
  from reports r join profiles p on p.id = r.reporter where r.target_type = new.target_type and r.target_id = new.target_id;
  if (people_n >= 3 and networks >= 2) or exists (select 1 from admins where user_id = new.reporter) then
    execute format('update public.%I set status = ''hidden'' where id = $1', public.review_table(new.target_type)) using new.target_id;
  end if;
  return null;
end $$;
drop trigger if exists reports_people on public.reports;
create trigger reports_people after insert on public.reports
  for each row when (new.target_type in ('profile', 'message', 'talk_comment', 'drive')) execute function public.report_people();
insert into public.people (id) select distinct p.id from public.reports r join public.profiles p on p.id = r.target_id
  where r.target_type = 'profile' on conflict do nothing;

-- A ban also hides what's new here (review_decide in 0024 covers the rest).
create or replace function public.hide_banned() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update people set status = 'hidden' where id = new.user_id;
  update messages set status = 'hidden' where author = new.user_id;
  update shared_drives set status = 'hidden' where author = new.user_id;
  update talk_comments set status = 'hidden' where author = new.user_id;
  delete from friends where new.user_id in (a, b);
  return null;
end $$;
drop trigger if exists bans_hide on public.bans;
create trigger bans_hide after insert on public.bans for each row execute function public.hide_banned();

-- ---------------------------------------------------------------- who may call what
do $$
declare f text;
begin
  foreach f in array array['has_handle()', 'are_friends(uuid)', 'knows(uuid)', 'friend_state(uuid)', 'avatar_key(uuid)',
      'can_see_drive(public.shared_drives)', 'unfriend_on_block()', 'convoy_running(uuid)', 'forget_ref()', 'review_table(text)',
      'report_people()', 'hide_banned()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated';
  end loop;
  foreach f in array array['can_see_ref(text)', 'set_person(text, uuid, boolean, text)', 'person_page(uuid, text)', 'find_people(text)',
      'ask_friend(uuid)', 'answer_friend(uuid, boolean)', 'remove_friend(uuid)', 'my_friends()',
      'send_message(text, uuid, uuid)', 'read_messages(uuid, uuid, timestamptz)', 'inbox()', 'people_waiting()', 'delete_message(uuid)',
      'share_drive(uuid, text, jsonb, numeric, date, text, text, text, jsonb, int, int, numeric, text)', 'drives(uuid, timestamptz)', 'delete_drive(uuid)',
      'talk_counts(text[])', 'talk(text)', 'say(text, text)', 'unsay(uuid)', 'like_ref(text, boolean)', 'likers(text)',
      'feed(timestamptz, text, uuid, text)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
