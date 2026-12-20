-- SpeedWatch backend, migration 0014: drives with friends.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once,
-- after 0013. Safe to run twice.
--
-- 1. Weekly drive board for clubs: each person's miles, number of drives and
--    time behind the wheel for the week (Monday start). Only those totals.
--    No routes, places, times of day or speeds are ever sent.
-- 2. "<handle> started driving": a single row per person saying they're
--    driving now, visible only to people who share a club with them. No
--    position. Hidden after 3 hours, cleared when the drive ends.
-- Both are opt-in in the app (club page toggles).

-- ---------------------------------------------------------------- helpers
create or replace function public.shares_club(p_other uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from club_members a join club_members b on a.club_id = b.club_id
    where a.user_id = auth.uid() and b.user_id = p_other)
$$;

-- ---------------------------------------------------------------- weekly totals
create table if not exists public.drive_weeks (
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  week_start date not null,
  miles numeric(8,1) not null default 0 check (miles between 0 and 10000),
  drives int not null default 0 check (drives between 0 and 1000),
  seconds int not null default 0 check (seconds between 0 and 604800),
  updated_at timestamptz not null default now(),
  primary key (user_id, week_start),
  check (extract(isodow from week_start) = 1)
);
alter table public.drive_weeks enable row level security;

drop policy if exists "own week rows" on public.drive_weeks;
create policy "own week rows" on public.drive_weeks for select to authenticated
  using (user_id = auth.uid() or shares_club(user_id));
drop policy if exists "write own week" on public.drive_weeks;
create policy "write own week" on public.drive_weeks for insert to authenticated
  with check (user_id = auth.uid() and week_start between current_date - 14 and current_date + 1);
drop policy if exists "update own week" on public.drive_weeks;
create policy "update own week" on public.drive_weeks for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists "delete own week" on public.drive_weeks;
create policy "delete own week" on public.drive_weeks for delete to authenticated using (user_id = auth.uid());

create or replace function public.club_drive_board(p_club uuid, p_week date)
returns table (user_id uuid, handle text, car text, miles numeric, drives int, seconds int)
language sql stable security definer set search_path = public as $$
  select w.user_id, p.handle, p.car, w.miles, w.drives, w.seconds
  from club_members m
  join drive_weeks w on w.user_id = m.user_id and w.week_start = p_week
  join profiles p on p.id = m.user_id
  where m.club_id = p_club and is_club_member(p_club)
  order by w.miles desc, w.drives desc
  limit 100
$$;

-- ---------------------------------------------------------------- driving now
create table if not exists public.drive_pings (
  user_id uuid primary key default auth.uid() references public.profiles (id) on delete cascade,
  started_at timestamptz not null default now(),
  ended_at timestamptz
);
alter table public.drive_pings enable row level security;
-- No direct policies: only the functions below read or write it.

create or replace function public.drive_started() returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from profiles where id = auth.uid()) then return; end if;
  -- At most one start a minute per person, so a flaky detector can't spam friends.
  insert into drive_pings (user_id, started_at, ended_at) values (auth.uid(), now(), null)
  on conflict (user_id) do update set started_at = now(), ended_at = null
    where drive_pings.started_at < now() - interval '1 minute' or drive_pings.ended_at is not null;
end $$;

create or replace function public.drive_ended() returns void
language sql security definer set search_path = public as $$
  update drive_pings set ended_at = now() where user_id = auth.uid() and ended_at is null
$$;

create or replace function public.crew_driving_now()
returns table (user_id uuid, handle text, car text, started_at timestamptz)
language sql stable security definer set search_path = public as $$
  select d.user_id, p.handle, p.car, d.started_at
  from drive_pings d join profiles p on p.id = d.user_id
  where d.ended_at is null and d.started_at > now() - interval '3 hours'
    and d.user_id <> auth.uid() and shares_club(d.user_id)
  order by d.started_at desc
  limit 50
$$;

revoke all on function public.drive_started() from anon;
revoke all on function public.drive_ended() from anon;
revoke all on function public.crew_driving_now() from anon;
revoke all on function public.club_drive_board(uuid, date) from anon;
