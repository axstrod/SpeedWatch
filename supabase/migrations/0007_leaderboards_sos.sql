-- SpeedWatch backend, migration 0007: smoothness leaderboards and crash SOS log.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once.
--
-- Leaderboards rank SMOOTHNESS only (0-100, from the phone's motion sensor).
-- No times, no speeds and no positions are ever sent or stored, so nothing
-- here can be read as a street race. A run with any over-limit camera alert
-- is refused by the server, the same rule the app's Apex coach uses.

create table public.run_scores (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  route_id text not null check (char_length(route_id) between 1 and 80),
  smoothness integer not null check (smoothness between 0 and 100),
  corners integer not null check (corners between 3 and 2000),
  created_at timestamptz not null default now()
);
create index run_scores_route on public.run_scores (route_id, smoothness desc);
alter table public.run_scores enable row level security;
create policy "see own scores" on public.run_scores for select to authenticated using (user_id = auth.uid());
create policy "delete own scores" on public.run_scores for delete to authenticated using (user_id = auth.uid());
-- No insert policy: scores only go in through submit_run_score() below.

-- Post a run's smoothness. Refused when the run had an over-limit alert,
-- fewer than 3 scored corners, or when you've posted 20 runs in the last hour.
create or replace function public.submit_run_score(p_route text, p_smoothness integer, p_corners integer, p_over_limit integer)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
  if coalesce(p_over_limit, 1) > 0 then raise exception 'runs with a speed alert do not count'; end if;
  if p_corners < 3 then raise exception 'too few corners'; end if;
  if (select count(*) from run_scores where user_id = auth.uid() and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'too many runs posted this hour';
  end if;
  insert into run_scores (user_id, route_id, smoothness, corners) values (auth.uid(), p_route, p_smoothness, p_corners);
end $$;
revoke all on function public.submit_run_score(text, integer, integer, integer) from public, anon;
grant execute on function public.submit_run_score(text, integer, integer, integer) to authenticated;

-- Each person's best smoothness on a route, top 50. Blocked users are hidden
-- both ways. p_since limits to a season (null = all time).
create or replace function public.leaderboard(p_route text, p_since timestamptz default null)
returns table (handle text, car text, smoothness integer, runs bigint, best_at timestamptz, is_me boolean)
language sql stable security definer set search_path = public as $$
  with best as (
    select distinct on (s.user_id) s.user_id, s.smoothness, s.created_at
    from run_scores s
    where s.route_id = p_route and (p_since is null or s.created_at >= p_since)
      and not exists (select 1 from blocks b where (b.blocker = auth.uid() and b.blocked = s.user_id)
                                              or (b.blocker = s.user_id and b.blocked = auth.uid()))
    order by s.user_id, s.smoothness desc, s.created_at asc
  )
  select p.handle, p.car, best.smoothness,
         (select count(*) from run_scores r where r.user_id = best.user_id and r.route_id = p_route) as runs,
         best.created_at, best.user_id = auth.uid()
  from best join profiles p on p.id = best.user_id
  order by best.smoothness desc, best.created_at asc
  limit 50
$$;
revoke all on function public.leaderboard(text, timestamptz) from public, anon;
grant execute on function public.leaderboard(text, timestamptz) to authenticated;

-- ---------------------------------------------------------------- crash SOS
-- When the app detects a crash and you don't cancel within 30 seconds, it
-- asks the "sos" Edge Function to text your emergency contact. The function
-- logs each send here (service role only) to cap it at 3 an hour per account.
create table public.sos_log (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  delivered boolean not null default false,
  detail text
);
alter table public.sos_log enable row level security;
-- No policies: only the Edge Function (service role) reads and writes it.
