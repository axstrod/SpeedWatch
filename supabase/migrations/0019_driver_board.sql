-- CurveCrew backend, migration 0019: the free Leaderboard for everyone.
--   * Smoothest drivers, a fresh ranking every week (Monday start)
--   * Most miles, this week and all time
-- Never ranks speed, and no speed, route, place or time of day is sent.
-- Off until a person joins in the app. Leaving deletes their rows.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
-- Only adds things: one table for weekly totals, one for removals, 3 functions.

create table if not exists public.driver_weeks (
  user_id uuid not null references public.profiles (id) on delete cascade,
  week_start date not null check (extract(isodow from week_start) = 1),
  miles numeric(7,1) not null check (miles between 0 and 7000),
  seconds int not null check (seconds between 0 and 604800),
  drives int not null check (drives between 0 and 1000),
  -- Average smoothness of the week's drives that count, and what it's made of.
  smooth numeric(4,1) check (smooth between 0 and 100),
  smooth_drives int not null default 0 check (smooth_drives between 0 and drives),
  smooth_miles numeric(7,1) not null default 0 check (smooth_miles between 0 and miles),
  updated_at timestamptz not null default now(),
  primary key (user_id, week_start)
);
create index if not exists driver_weeks_week on public.driver_weeks (week_start);
-- No policies: people reach it only through the functions below.
alter table public.driver_weeks enable row level security;
revoke all on public.driver_weeks from anon, authenticated;

-- Takes someone off the boards (cheating, or a bad handle):
--   insert into public.driver_board_removed (user_id) select id from public.profiles where handle = 'name';
create table if not exists public.driver_board_removed (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.driver_board_removed enable row level security;
revoke all on public.driver_board_removed from anon, authenticated;

-- ---------------------------------------------------------------- send my week
-- The phone sends totals for the whole week, replacing what was there. The
-- server can't watch anyone drive, so it refuses what can't be true: more
-- driving than the week has had so far, more than 90 mph on average, or miles
-- growing faster than time has passed since the last update.
create or replace function public.submit_driver_week(p_week date, p_miles numeric, p_seconds int, p_drives int,
                                                     p_smooth numeric, p_smooth_drives int, p_smooth_miles numeric)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); old driver_weeks; so_far numeric; since_last numeric;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = me) then raise exception 'pick a handle first'; end if;
  if p_week is null or p_miles is null or p_seconds is null or p_drives is null
     or p_smooth_drives is null or p_smooth_miles is null then raise exception 'something is missing'; end if;
  if extract(isodow from p_week) <> 1 or p_week > (now() + interval '14 hours')::date or p_week < current_date - 14 then
    raise exception 'only this week and last week count';
  end if;
  -- Hours since the week began in the earliest time zone.
  so_far := least(168, extract(epoch from now() - ((p_week::timestamp at time zone 'UTC') - interval '14 hours')) / 3600);
  if p_seconds / 3600.0 > so_far then raise exception 'more driving than the week has had'; end if;
  if p_miles > 90 * p_seconds / 3600.0 + 5 then raise exception 'too many miles for the time driven'; end if;
  perform pg_advisory_xact_lock(hashtext('driver_weeks:' || me::text));
  select * into old from driver_weeks where user_id = me and week_start = p_week;
  if found then
    since_last := extract(epoch from now() - old.updated_at) / 3600;
    if p_miles - old.miles > 90 * since_last + 5 then raise exception 'too many miles since the last update'; end if;
    -- Nothing new: keep the old time, so polling can't hide the check above.
    if old.miles = round(p_miles, 1) and old.seconds = p_seconds and old.drives = p_drives
       and old.smooth is not distinct from round(p_smooth, 1) and old.smooth_drives = p_smooth_drives
       and old.smooth_miles = round(p_smooth_miles, 1) then return; end if;
  end if;
  insert into driver_weeks (user_id, week_start, miles, seconds, drives, smooth, smooth_drives, smooth_miles)
  values (me, p_week, p_miles, p_seconds, p_drives, p_smooth, p_smooth_drives, p_smooth_miles)
  on conflict (user_id, week_start) do update set
    miles = excluded.miles, seconds = excluded.seconds, drives = excluded.drives, smooth = excluded.smooth,
    smooth_drives = excluded.smooth_drives, smooth_miles = excluded.smooth_miles, updated_at = now();
end $$;

-- ---------------------------------------------------------------- the rankings
-- p_board: 'smooth' or 'miles'. p_week: a Monday, or null for all time (miles only).
-- Top 50, plus your own row wherever you are. Smoothness needs 3 drives and 20
-- miles that count, so one short easy drive can't win the week. Ranks are the
-- same for everyone; people you blocked (or who blocked you) are just not shown.
create or replace function public.driver_board(p_board text, p_week date default null)
returns table (place bigint, people bigint, handle text, car text, score numeric, miles numeric, drives bigint, is_me boolean)
language sql stable security definer set search_path = public as $$
  with totals as (
    select w.user_id, max(w.smooth) as smooth, sum(w.miles) as miles, sum(w.drives) as drives,
           sum(w.smooth_drives) as smooth_drives, sum(w.smooth_miles) as smooth_miles
    from driver_weeks w
    where (p_week is null or w.week_start = p_week)
      and not exists (select 1 from driver_board_removed r where r.user_id = w.user_id)
    group by w.user_id
  ), scored as (
    select user_id, smooth as score, smooth_miles as miles, smooth_drives as drives from totals
    where p_board = 'smooth' and p_week is not null and smooth is not null and smooth_drives >= 3 and smooth_miles >= 20
    union all
    select user_id, miles, miles, drives from totals where p_board = 'miles' and miles > 0
  ), ranked as (
    select s.*, rank() over (order by s.score desc) as place, count(*) over () as people from scored s
  )
  select r.place, r.people, p.handle, p.car, r.score, r.miles, r.drives::bigint, r.user_id = auth.uid()
  from ranked r join profiles p on p.id = r.user_id
  where auth.uid() is not null and (r.place <= 50 or r.user_id = auth.uid())
    and not exists (select 1 from blocks b where (b.blocker = auth.uid() and b.blocked = r.user_id)
                                            or (b.blocker = r.user_id and b.blocked = auth.uid()))
  order by r.place, r.miles desc, p.handle
  limit 200
$$;

create or replace function public.leave_driver_board() returns void
language sql security definer set search_path = public as $$
  delete from driver_weeks where user_id = auth.uid()
$$;

revoke all on function public.submit_driver_week(date, numeric, int, int, numeric, int, numeric) from public, anon;
revoke all on function public.driver_board(text, date) from public, anon;
revoke all on function public.leave_driver_board() from public, anon;
grant execute on function public.submit_driver_week(date, numeric, int, int, numeric, int, numeric) to authenticated;
grant execute on function public.driver_board(text, date) to authenticated;
grant execute on function public.leave_driver_board() to authenticated;
