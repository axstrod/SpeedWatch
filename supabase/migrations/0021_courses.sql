-- CurveCrew backend, migration 0021: custom drives and course records.
--   * People publish drives they made from pins; anyone can drive them for free.
--     Each account's first 3 published drives are free, more need Premium.
--   * Each published drive has a course record: the SMOOTHEST run. Never the
--     fastest. No time and no speed is sent, stored or shown.
--   * Published drives can be reported, hidden and blocked like other posts
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
-- Only adds things: 3 tables, their functions, and 'course' as something you can report.
-- Needs 0012, 0016, 0017 and 0019.

create table if not exists public.courses (
  id uuid primary key default gen_random_uuid(),
  author uuid not null references public.profiles (id) on delete cascade,
  local_id uuid not null,
  name text not null check (char_length(btrim(name)) between 3 and 60),
  blurb text check (char_length(blurb) <= 280),
  line jsonb not null,                    -- [[lat, lng], ...] along the road
  pins jsonb not null,                    -- [[lat, lng], ...] in driving order, no names
  start_lat double precision not null,
  start_lng double precision not null,
  miles numeric(5,1) not null check (miles between 1 and 150),
  corners int not null check (corners between 0 and 5000),
  expected_seconds int not null check (expected_seconds between 60 and 43200),
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now(),
  unique (author, local_id)
);
create index if not exists courses_start on public.courses (start_lat, start_lng);
-- No policies: people reach both tables only through the functions below.
alter table public.courses enable row level security;
revoke all on public.courses from anon, authenticated;

-- One row per person per drive: their smoothest run.
create table if not exists public.course_efforts (
  course_id uuid not null references public.courses (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  best numeric(4,1) not null,
  best_at timestamptz not null default now(),
  tries int not null default 1,
  last_finished timestamptz not null,     -- only to refuse impossible repeats; never shown
  primary key (course_id, user_id)
);
create index if not exists course_efforts_user on public.course_efforts (user_id);
alter table public.course_efforts enable row level security;
revoke all on public.course_efforts from anon, authenticated;

-- How many drives each account has ever published. Taking one down doesn't give
-- the free one back. No policies: only publish_course writes it.
create table if not exists public.course_publish_counts (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  published int not null default 0
);
alter table public.course_publish_counts enable row level security;
revoke all on public.course_publish_counts from anon, authenticated;

-- Posting limit (0011) and word filter (0017).
create index if not exists courses_poster_time on public.courses (author, created_at desc);
drop trigger if exists courses_posting_limit on public.courses;
create trigger courses_posting_limit before insert on public.courses
  for each row execute function public.posting_limit('author', '10', '1 day');
drop trigger if exists courses_content_filter on public.courses;
create trigger courses_content_filter before insert or update of name, blurb on public.courses
  for each row execute function public.content_filter('name', 'blurb');

-- ---------------------------------------------------------------- reporting
alter table public.reports drop constraint if exists reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('post', 'comment', 'profile', 'event', 'hazard', 'ride', 'trail_post', 'show', 'spot', 'build', 'course'));

-- Same rule as 0012 (3 people on 2 networks, or one admin). A trigger of its
-- own, so auto_hide() for everything else stays exactly as it is.
create or replace function public.auto_hide_course() returns trigger
language plpgsql security definer set search_path = public as $$
declare people int; networks int;
begin
  select count(distinct r.reporter), count(distinct coalesce(r.ip_hash, r.reporter::text))
    into people, networks
  from reports r join profiles p on p.id = r.reporter
  where r.target_type = 'course' and r.target_id = new.target_id;
  if (people >= 3 and networks >= 2) or exists (select 1 from admins a where a.user_id = new.reporter) then
    update courses set status = 'hidden' where id = new.target_id;
  end if;
  return new;
end $$;
revoke all on function public.auto_hide_course() from public, anon, authenticated;
drop trigger if exists reports_auto_hide_course on public.reports;
create trigger reports_auto_hide_course after insert on public.reports
  for each row when (new.target_type = 'course') execute function public.auto_hide_course();

-- ---------------------------------------------------------------- helpers
-- True when p is a list of n [lat, lng] pairs with real coordinates.
create or replace function public.valid_points(p jsonb, p_min int, p_max int) returns boolean
language plpgsql immutable set search_path = public as $$
declare e jsonb;
begin
  if p is null or jsonb_typeof(p) <> 'array' or jsonb_array_length(p) not between p_min and p_max then return false; end if;
  for e in select value from jsonb_array_elements(p) loop
    if jsonb_typeof(e) <> 'array' or jsonb_array_length(e) <> 2
       or jsonb_typeof(e -> 0) <> 'number' or jsonb_typeof(e -> 1) <> 'number' then return false; end if;
    if (e ->> 0)::numeric not between -90 and 90 or (e ->> 1)::numeric not between -180 and 180 then return false; end if;
  end loop;
  return true;
end $$;
revoke all on function public.valid_points(jsonb, int, int) from public, anon, authenticated;

-- Blocked either way.
create or replace function public.block_between(p_other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from blocks b where (b.blocker = auth.uid() and b.blocked = p_other)
                                           or (b.blocker = p_other and b.blocked = auth.uid()))
$$;
revoke all on function public.block_between(uuid) from public, anon, authenticated;

create or replace function public.can_see_course(p_id uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and exists (
    select 1 from courses c where c.id = p_id
      and (c.author = auth.uid() or public.is_admin() or (c.status = 'visible' and not public.block_between(c.author))))
$$;
revoke all on function public.can_see_course(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- publish (3 free, then Premium)
-- How many of your 3 free ones are left, or null with Premium (no limit but the 50).
create or replace function public.free_course_publishes_left() returns int
language sql stable security definer set search_path = public as $$
  select case when public.premium_purchase(auth.uid()) is not null or public.is_admin() then null
         else greatest(0, 3 - coalesce((select published from course_publish_counts where user_id = auth.uid()), 0)) end
$$;

create or replace function public.publish_course(p_local_id uuid, p_name text, p_blurb text, p_line jsonb, p_pins jsonb,
                                                 p_miles numeric, p_corners int, p_expected_seconds int)
returns uuid language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); new_id uuid;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = me) then raise exception 'pick a handle first'; end if;
  if not public.valid_points(p_line, 2, 4000) or not public.valid_points(p_pins, 2, 25) then
    raise exception 'that route can''t be published';
  end if;
  perform pg_advisory_xact_lock(hashtext('courses:' || me::text));
  -- A double tap, or a retry after a lost answer: the drive is already up.
  select id into new_id from courses where author = me and local_id = p_local_id;
  if found then return new_id; end if;
  if public.free_course_publishes_left() = 0 then
    raise exception 'you''ve used your 3 free published drives. Publishing more needs Premium';
  end if;
  if (select count(*) from courses where author = me) >= 50 then raise exception 'you have 50 published drives already'; end if;
  insert into courses (author, local_id, name, blurb, line, pins, start_lat, start_lng, miles, corners, expected_seconds)
  values (me, p_local_id, btrim(p_name), nullif(btrim(p_blurb), ''), p_line, p_pins,
          (p_line -> 0 ->> 0)::float8, (p_line -> 0 ->> 1)::float8, p_miles, p_corners, p_expected_seconds)
  returning id into new_id;
  insert into course_publish_counts (user_id, published) values (me, 1)
  on conflict (user_id) do update set published = course_publish_counts.published + 1;
  -- Same approval rule as posts and builds.
  if (select value from app_settings where key = 'auto_approve') = 'true' then
    update courses set status = 'visible' where id = new_id;
  end if;
  return new_id;
end $$;

-- Takes your drive down, with its leaderboard. Works without Premium.
create or replace function public.unpublish_course(p_id uuid) returns void
language sql security definer set search_path = public as $$
  delete from courses where id = p_id and (author = auth.uid() or public.is_admin())
$$;

-- ---------------------------------------------------------------- browse
-- Published drives that start near a point, nearest first, plus your own
-- wherever they are. The record is the best score; its holder's name is left
-- out when one of you blocked the other.
create or replace function public.course_feed(p_lat double precision, p_lng double precision,
                                              p_within_miles int default 150, p_limit int default 60)
returns table (id uuid, local_id uuid, author uuid, handle text, name text, blurb text, miles numeric, corners int,
               start_lat double precision, start_lng double precision, away numeric, status public.mod_status,
               drivers bigint, record numeric, record_handle text, my_best numeric, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  with near as (
    select c.*, 3958.8 * 2 * asin(least(1, sqrt(
             power(sin(radians(c.start_lat - p_lat) / 2), 2)
             + cos(radians(p_lat)) * cos(radians(c.start_lat)) * power(sin(radians(c.start_lng - p_lng) / 2), 2)))) as away
    from courses c
    where auth.uid() is not null
      and (c.author = auth.uid() or (c.status = 'visible' and not public.block_between(c.author)))
  ), picked as (
    select * from near n where n.author = auth.uid() or n.away <= least(greatest(p_within_miles, 1), 500)
    order by (n.author = auth.uid()) desc, n.away limit least(greatest(p_limit, 1), 150)
  )
  select n.id, case when n.author = auth.uid() then n.local_id end, n.author, p.handle, n.name, n.blurb, n.miles, n.corners,
         n.start_lat, n.start_lng, round(n.away::numeric, 1), n.status,
         (select count(*) from course_efforts e where e.course_id = n.id
            and not exists (select 1 from driver_board_removed r where r.user_id = e.user_id)),
         top.best, case when not public.block_between(top.user_id) then tp.handle end,
         (select e.best from course_efforts e where e.course_id = n.id and e.user_id = auth.uid()), n.created_at
  from picked n join profiles p on p.id = n.author
  left join lateral (
    select e.user_id, e.best from course_efforts e
    where e.course_id = n.id and not exists (select 1 from driver_board_removed r where r.user_id = e.user_id)
    order by e.best desc, e.best_at limit 1) top on true
  left join profiles tp on tp.id = top.user_id
  order by n.away
$$;

-- The road itself, loaded when you open a drive.
create or replace function public.course_route(p_id uuid)
returns table (line jsonb, pins jsonb, expected_seconds int)
language sql stable security definer set search_path = public as $$
  select c.line, c.pins, c.expected_seconds from courses c where c.id = p_id and public.can_see_course(p_id)
$$;

-- ---------------------------------------------------------------- course record
-- Top 25, plus your own row wherever you are. A tie goes to whoever got there
-- first, so taking a record means beating it.
create or replace function public.course_board(p_id uuid)
returns table (place bigint, people bigint, user_id uuid, handle text, car text, best numeric, best_on date, is_me boolean)
language sql stable security definer set search_path = public as $$
  with ranked as (
    select e.*, row_number() over (order by e.best desc, e.best_at, e.user_id) as place, count(*) over () as people
    from course_efforts e
    where e.course_id = p_id and not exists (select 1 from driver_board_removed r where r.user_id = e.user_id)
  )
  select r.place, r.people, r.user_id, p.handle, p.car, r.best, r.best_at::date, r.user_id = auth.uid()
  from ranked r join profiles p on p.id = r.user_id
  where public.can_see_course(p_id) and (r.place <= 25 or r.user_id = auth.uid()) and not public.block_between(r.user_id)
  order by r.place
$$;

-- Sends one finished run. The server can't watch anyone drive, so it refuses
-- what can't be true: a score above what the formula can give (94.5), too few
-- moments to score, or two runs closer together than the drive takes at 90 mph.
-- p_finished keeps a queued run from counting twice; it is not shown to anyone.
create or replace function public.submit_course_effort(p_id uuid, p_smooth numeric, p_inputs int, p_finished timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); c courses; mine course_efforts; old_top numeric; top_user uuid; s numeric := round(p_smooth, 1);
        r record; again boolean := false;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = me) then raise exception 'pick a handle first'; end if;
  if not public.can_see_course(p_id) then raise exception 'this drive isn''t published any more'; end if;
  if s is null or s not between 0 and 94.5 or p_inputs is null or p_inputs not between 5 and 5000 then
    raise exception 'that score can''t be right';
  end if;
  if p_finished is null or p_finished > now() + interval '10 minutes' or p_finished < now() - interval '14 days' then
    raise exception 'that run is too old to count';
  end if;
  select * into c from courses where id = p_id;
  -- One person's runs, then one drive's runs, in the same order every time.
  perform pg_advisory_xact_lock(hashtext('course_efforts:' || me::text));
  perform pg_advisory_xact_lock(hashtext('course:' || p_id::text));
  select e.best, e.user_id into old_top, top_user from course_efforts e
    where e.course_id = p_id and not exists (select 1 from driver_board_removed x where x.user_id = e.user_id)
    order by e.best desc, e.best_at limit 1;
  select * into mine from course_efforts where course_id = p_id and user_id = me;
  again := mine.user_id is not null and mine.last_finished = p_finished;
  if not again then
    if exists (select 1 from course_efforts e where e.user_id = me
               and abs(extract(epoch from e.last_finished - p_finished)) < c.miles * 40) then
      raise exception 'too soon after your last run';
    end if;
    insert into course_efforts (course_id, user_id, best, last_finished) values (p_id, me, s, p_finished)
    on conflict (course_id, user_id) do update set
      best_at = case when excluded.best > course_efforts.best then now() else course_efforts.best_at end,
      best = greatest(course_efforts.best, excluded.best),
      tries = course_efforts.tries + 1, last_finished = excluded.last_finished;
  end if;
  select b.place, b.people, b.best into r from course_board(p_id) b where b.is_me;
  return jsonb_build_object('place', r.place, 'people', r.people, 'best', r.best,
    'record', not again and r.place = 1 and (old_top is null or s > old_top),
    'old_record', old_top, 'mine_before', top_user is not distinct from me and old_top is not null);
end $$;

-- Takes your score off one drive.
create or replace function public.remove_course_effort(p_id uuid) returns void
language sql security definer set search_path = public as $$
  delete from course_efforts where course_id = p_id and user_id = auth.uid()
$$;

do $$
declare f text;
begin
  foreach f in array array['publish_course(uuid, text, text, jsonb, jsonb, numeric, int, int)', 'unpublish_course(uuid)', 'free_course_publishes_left()',
                           'course_feed(double precision, double precision, int, int)', 'course_route(uuid)',
                           'course_board(uuid)', 'submit_course_effort(uuid, numeric, int, timestamptz)', 'remove_course_effort(uuid)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
