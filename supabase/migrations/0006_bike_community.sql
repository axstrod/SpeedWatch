-- SpeedWatch backend, migration 0006: bike rides, trail reviews and trail updates.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once.
--
-- Privacy: the app trims the first and last 300 m of every ride and only sends
-- points inside the trail area, so a track never shows where a rider lives.
-- The server checks the area again and refuses anything outside it.

-- ---------------------------------------------------------------- rides

create table public.bike_rides (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  trail_ids text[] not null default '{}' check (cardinality(trail_ids) <= 60),
  distance_m integer not null check (distance_m between 0 and 300000),
  duration_s integer not null check (duration_s between 0 and 86400),
  gain_ft integer check (gain_ft between 0 and 30000),
  track jsonb not null check (jsonb_typeof(track) = 'array' and jsonb_array_length(track) between 2 and 3000),
  started_at timestamptz not null,
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now()
);
create index bike_rides_recent on public.bike_rides (created_at desc);
alter table public.bike_rides enable row level security;

-- Every point must be [lat, lng] or [lat, lng, t] inside the trail area (UCSC, Pogonip, Henry Cowell, Wilder Ranch).
create or replace function public.bike_track_ok() returns trigger
language plpgsql set search_path = public as $$
declare p jsonb;
begin
  for p in select * from jsonb_array_elements(new.track) loop
    if jsonb_typeof(p) <> 'array' or jsonb_array_length(p) < 2
       or (p->>0)::double precision not between 36.94 and 37.08
       or (p->>1)::double precision not between -122.14 and -121.99 then
      raise exception 'ride track must stay inside the trail area';
    end if;
  end loop;
  return new;
end $$;
create trigger bike_rides_track_ok before insert or update of track on public.bike_rides
  for each row execute function public.bike_track_ok();

create policy "read visible rides, and your own" on public.bike_rides
  for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "upload own pending ride" on public.bike_rides
  for insert to authenticated with check (author = auth.uid() and status = 'pending');
create policy "delete own ride" on public.bike_rides
  for delete to authenticated using (author = auth.uid() or public.is_admin());
revoke update on public.bike_rides from authenticated;

-- ---------------------------------------------------------------- trail posts (reviews + updates)

create table public.trail_posts (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  trail_id text not null check (char_length(trail_id) between 3 and 80),
  kind text not null check (kind in ('review', 'update')),
  rating smallint check (rating between 1 and 5),
  condition text check (condition in ('dry', 'tacky', 'dusty', 'muddy', 'wet', 'downed_tree', 'overgrown', 'closed', 'other')),
  body text check (char_length(body) <= 1000),
  ride_id uuid references public.bike_rides (id) on delete set null,
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now(),
  check (kind <> 'review' or rating is not null),
  check (rating is not null or condition is not null or char_length(coalesce(body, '')) > 0)
);
create index trail_posts_trail on public.trail_posts (trail_id, created_at desc);
alter table public.trail_posts enable row level security;

create policy "read visible trail posts, and your own" on public.trail_posts
  for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "create own pending trail post" on public.trail_posts
  for insert to authenticated
  with check (author = auth.uid() and status = 'pending'
              and (ride_id is null or exists (select 1 from bike_rides r where r.id = ride_id and r.author = auth.uid())));
create policy "delete own trail post" on public.trail_posts
  for delete to authenticated using (author = auth.uid() or public.is_admin());
revoke update on public.trail_posts from authenticated;

-- Max 20 trail posts per person per hour (spam brake).
create or replace function public.trail_posts_rate() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from trail_posts where author = new.author and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'slow down: too many trail posts this hour';
  end if;
  return new;
end $$;
create trigger trail_posts_rate before insert on public.trail_posts
  for each row execute function public.trail_posts_rate();

-- Test project: go live at once (same switch as photo posts).
create trigger bike_rides_auto_approve after insert on public.bike_rides
  for each row execute function public.auto_approve();
create trigger trail_posts_auto_approve after insert on public.trail_posts
  for each row execute function public.auto_approve();

-- ---------------------------------------------------------------- summary per trail

-- Average rating (all time), review count, and the latest condition reported in the last 7 days.
create or replace function public.trail_summary()
returns table (trail_id text, avg_rating numeric, reviews bigint, last_condition text, condition_at timestamptz, updates_7d bigint)
language sql stable security definer set search_path = public as $$
  select t.trail_id,
         round(avg(t.rating) filter (where t.kind = 'review'), 1),
         count(*) filter (where t.kind = 'review'),
         (array_agg(t.condition order by t.created_at desc) filter (where t.condition is not null and t.created_at > now() - interval '7 days'))[1],
         max(t.created_at) filter (where t.condition is not null and t.created_at > now() - interval '7 days'),
         count(*) filter (where t.created_at > now() - interval '7 days')
  from trail_posts t
  where t.status = 'visible' and not public.is_blocked(t.author)
  group by t.trail_id;
$$;
revoke all on function public.trail_summary() from public, anon;
grant execute on function public.trail_summary() to authenticated;

-- ---------------------------------------------------------------- reports

alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('post', 'comment', 'profile', 'event', 'hazard', 'ride', 'trail_post'));

create or replace function public.auto_hide() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(distinct reporter) from reports
      where target_type = new.target_type and target_id = new.target_id) >= 3 then
    if new.target_type = 'post' then
      update posts set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'comment' then
      update comments set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'event' then
      update meet_events set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'hazard' then
      update road_hazards set expires_at = now() where id = new.target_id;
    elsif new.target_type = 'ride' then
      update bike_rides set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'trail_post' then
      update trail_posts set status = 'hidden' where id = new.target_id;
    end if;
  end if;
  return new;
end $$;

-- Signed-out (anon) requests get nothing at all, same as the other tables.
revoke all on public.bike_rides, public.trail_posts from anon;
