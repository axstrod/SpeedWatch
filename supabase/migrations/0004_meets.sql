-- SpeedWatch backend, migration 0004: meets and live status from check-ins.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once.
--
-- How status works:
--   * You can only check in when the app says you're within the meet's radius.
--     The server re-checks the distance, then throws your position away: only
--     "this account said On at 9:41" is stored, never where you were.
--   * Status = what people reported in the last 2 hours, newest first.
--   * One check-in per person per meet every 10 minutes (stops spam).
--   * Nobody can see who checked in, only the counts.

create table public.meets (
  id text primary key,
  name text not null,
  place text not null,
  schedule text not null,
  note text,
  lat double precision not null,
  lng double precision not null,
  radius_m integer not null default 500,
  scenes text[] not null default '{}',
  created_at timestamptz not null default now()
);
alter table public.meets enable row level security;
create policy "signed-in users read meets" on public.meets for select to authenticated using (true);
-- No write policies: meets are added by you in the dashboard (Table Editor).

insert into public.meets (id, name, place, schedule, note, lat, lng, radius_m, scenes) values
  ('santana-row', 'Santana Row', 'San José', 'Sat mornings',
   'The big urban meet. Gets moved and shut down, so status matters most here.',
   37.3209, -121.9478, 500, '{exotics,euro,jdm}'),
  ('eastridge', 'Eastridge Lot', 'San José', 'Fri/Sat nights',
   'Backup when Santana is dead. Sideshow risk Saturday nights.',
   37.3268, -121.8121, 600, '{jdm,muscle,trucks}'),
  ('alices', 'Alice''s Restaurant', 'Skyline at 84', 'Sun mornings',
   'Historic bike and car meet. Private lot, buy something.',
   37.3866, -122.2637, 300, '{bikes,euro,canyon}');

create table public.meet_checkins (
  id uuid primary key default gen_random_uuid(),
  meet_id text not null references public.meets (id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  status text not null check (status in ('on', 'dead', 'moved', 'cancelled', 'cops')),
  created_at timestamptz not null default now()
);
create index meet_checkins_recent on public.meet_checkins (meet_id, created_at desc);
alter table public.meet_checkins enable row level security;
create policy "see own check-ins" on public.meet_checkins for select to authenticated using (user_id = auth.uid());
-- No insert policy: check-ins only go through check_in() below, which verifies distance.

-- Check in at a meet. Distance is verified here and the position is not stored.
create or replace function public.check_in(p_meet text, p_status text, p_lat double precision, p_lng double precision)
returns void language plpgsql security definer set search_path = public as $$
declare m meets; d double precision;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into m from meets where id = p_meet;
  if not found then raise exception 'unknown meet'; end if;
  -- Haversine distance in metres.
  d := 2 * 6371000 * asin(sqrt(
         power(sin(radians(p_lat - m.lat) / 2), 2) +
         cos(radians(m.lat)) * cos(radians(p_lat)) * power(sin(radians(p_lng - m.lng) / 2), 2)));
  if d > m.radius_m then raise exception 'too far from the meet (% m)', round(d); end if;
  if exists (select 1 from meet_checkins where meet_id = p_meet and user_id = auth.uid()
             and created_at > now() - interval '10 minutes') then
    raise exception 'already checked in in the last 10 minutes';
  end if;
  insert into meet_checkins (meet_id, user_id, status) values (p_meet, auth.uid(), p_status);
end $$;
revoke all on function public.check_in(text, text, double precision, double precision) from public, anon;
grant execute on function public.check_in(text, text, double precision, double precision) to authenticated;

-- Live status for every meet: counts per status over the last 2 hours and the
-- newest report. No user ids leave the database.
create or replace function public.meet_status()
returns table (meet_id text, latest_status text, latest_at timestamptz,
               on_count bigint, dead_count bigint, moved_count bigint, cancelled_count bigint, cops_count bigint)
language sql stable security definer set search_path = public as $$
  select m.id,
         (select c.status from meet_checkins c where c.meet_id = m.id and c.created_at > now() - interval '2 hours'
          order by c.created_at desc limit 1),
         (select max(c.created_at) from meet_checkins c where c.meet_id = m.id and c.created_at > now() - interval '2 hours'),
         count(*) filter (where c.status = 'on'),
         count(*) filter (where c.status = 'dead'),
         count(*) filter (where c.status = 'moved'),
         count(*) filter (where c.status = 'cancelled'),
         count(*) filter (where c.status = 'cops')
  from meets m
  left join meet_checkins c on c.meet_id = m.id and c.created_at > now() - interval '2 hours'
  group by m.id;
$$;
revoke all on function public.meet_status() from public, anon;
grant execute on function public.meet_status() to authenticated;
