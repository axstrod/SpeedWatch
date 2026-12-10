-- SpeedWatch backend, migration 0005: meet events with RSVPs, and road hazard reports.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once.
--
-- Meet events: anyone with a handle can post a one-off meet (title, place,
--   time, scenes). Others RSVP "going" or "maybe". Nobody sees who RSVP'd,
--   only the counts. Events go through the same moderation as photos
--   (auto-approve on the test project, 3 reports hide it).
-- Hazards: gravel, wet, debris, cyclists, closed... reported from the road
--   (the app only offers it when you're on that road). They expire on their
--   own (2 hours, closures 6 hours). Two "it's gone" votes clear one early.
--   Nobody sees who reported.

-- ---------------------------------------------------------------- meet events

create table public.meet_events (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  title text not null check (char_length(title) between 3 and 80),
  place text not null check (char_length(place) between 1 and 120),
  lat double precision not null check (lat between -90 and 90),
  lng double precision not null check (lng between -180 and 180),
  starts_at timestamptz not null,
  ends_at timestamptz,
  scenes text[] not null default '{}',
  note text check (char_length(note) <= 500),
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now(),
  check (ends_at is null or (ends_at > starts_at and ends_at <= starts_at + interval '12 hours'))
);
create index meet_events_time on public.meet_events (starts_at);
alter table public.meet_events enable row level security;

create policy "read visible events, and your own" on public.meet_events for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "create own pending event" on public.meet_events for insert to authenticated
  with check (author = auth.uid() and status = 'pending'
              and starts_at > now() - interval '1 hour' and starts_at < now() + interval '60 days');
create policy "delete own event" on public.meet_events for delete to authenticated
  using (author = auth.uid() or public.is_admin());

create trigger meet_events_auto_approve after insert on public.meet_events
  for each row execute function public.auto_approve();

create table public.meet_rsvps (
  event_id uuid not null references public.meet_events (id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  answer text not null check (answer in ('going', 'maybe')),
  created_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
alter table public.meet_rsvps enable row level security;
create policy "see own rsvps" on public.meet_rsvps for select to authenticated using (user_id = auth.uid());
create policy "rsvp" on public.meet_rsvps for insert to authenticated with check (user_id = auth.uid());
create policy "change rsvp" on public.meet_rsvps for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "un-rsvp" on public.meet_rsvps for delete to authenticated using (user_id = auth.uid());

-- Upcoming events (ended less than 2 hours ago, or not ended), with counts
-- and your own answer. Same visibility rule as the table.
create or replace function public.upcoming_events()
returns table (id uuid, author_handle text, mine boolean, title text, place text, lat double precision, lng double precision,
               starts_at timestamptz, ends_at timestamptz, scenes text[], note text, status public.mod_status,
               going bigint, maybe bigint, my_answer text)
language sql stable security definer set search_path = public as $$
  select e.id, p.handle, e.author = auth.uid(), e.title, e.place, e.lat, e.lng, e.starts_at, e.ends_at, e.scenes, e.note, e.status,
         (select count(*) from meet_rsvps r where r.event_id = e.id and r.answer = 'going'),
         (select count(*) from meet_rsvps r where r.event_id = e.id and r.answer = 'maybe'),
         (select r.answer from meet_rsvps r where r.event_id = e.id and r.user_id = auth.uid())
  from meet_events e join profiles p on p.id = e.author
  where auth.uid() is not null
    and coalesce(e.ends_at, e.starts_at + interval '4 hours') > now() - interval '2 hours'
    and ((e.status = 'visible' and not public.is_blocked(e.author)) or e.author = auth.uid() or public.is_admin())
  order by e.starts_at;
$$;
revoke all on function public.upcoming_events() from public, anon;
grant execute on function public.upcoming_events() to authenticated;

-- ---------------------------------------------------------------- road hazards

create table public.road_hazards (
  id uuid primary key default gen_random_uuid(),
  reporter uuid not null default auth.uid() references auth.users (id) on delete cascade,
  road_id text not null check (char_length(road_id) <= 80),
  kind text not null check (kind in ('gravel', 'wet', 'debris', 'cyclists', 'closed', 'crash', 'animal', 'police', 'other')),
  lat double precision not null,
  lng double precision not null,
  note text check (char_length(note) <= 140),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index road_hazards_live on public.road_hazards (road_id, expires_at);
alter table public.road_hazards enable row level security;
create policy "see own hazard reports" on public.road_hazards for select to authenticated using (reporter = auth.uid());
-- No insert policy: reports go through report_hazard() (rate limit, expiry).

create table public.hazard_votes (
  hazard_id uuid not null references public.road_hazards (id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  vote text not null check (vote in ('still', 'gone')),
  created_at timestamptz not null default now(),
  primary key (hazard_id, user_id)
);
alter table public.hazard_votes enable row level security;
create policy "see own votes" on public.hazard_votes for select to authenticated using (user_id = auth.uid());

create or replace function public.report_hazard(p_road text, p_kind text, p_lat double precision, p_lng double precision, p_note text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if exists (select 1 from road_hazards where reporter = auth.uid() and road_id = p_road
             and created_at > now() - interval '5 minutes') then
    raise exception 'you just reported on this road, try again in a few minutes';
  end if;
  if (select count(*) from road_hazards where reporter = auth.uid() and created_at > now() - interval '1 day') >= 30 then
    raise exception 'daily hazard report limit reached';
  end if;
  insert into road_hazards (reporter, road_id, kind, lat, lng, note, expires_at)
  values (auth.uid(), p_road, p_kind, p_lat, p_lng, nullif(trim(p_note), ''),
          now() + case when p_kind = 'closed' then interval '6 hours' else interval '2 hours' end)
  returning id into new_id;
  return new_id;
end $$;
revoke all on function public.report_hazard(text, text, double precision, double precision, text) from public, anon;
grant execute on function public.report_hazard(text, text, double precision, double precision, text) to authenticated;

-- "Still there" pushes expiry out by 1 hour (max 12 h after the report);
-- 2 "gone" votes from different people end it now.
create or replace function public.vote_hazard(p_hazard uuid, p_vote text)
returns void language plpgsql security definer set search_path = public as $$
declare h road_hazards;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select * into h from road_hazards where id = p_hazard and expires_at > now();
  if not found then raise exception 'that hazard has already cleared'; end if;
  if h.reporter = auth.uid() and p_vote = 'still' then raise exception 'you reported this one'; end if;
  insert into hazard_votes (hazard_id, user_id, vote) values (p_hazard, auth.uid(), p_vote)
    on conflict (hazard_id, user_id) do update set vote = excluded.vote, created_at = now();
  if p_vote = 'still' then
    update road_hazards set expires_at = least(greatest(expires_at, now() + interval '1 hour'), created_at + interval '12 hours')
      where id = p_hazard;
  elsif (select count(*) from hazard_votes where hazard_id = p_hazard and vote = 'gone') >= 2
        or h.reporter = auth.uid() then
    update road_hazards set expires_at = now() where id = p_hazard;
  end if;
end $$;
revoke all on function public.vote_hazard(uuid, text) from public, anon;
grant execute on function public.vote_hazard(uuid, text) to authenticated;

-- Live hazards. Pass a road id, or null for every road. No reporter ids leave.
create or replace function public.live_hazards(p_road text default null)
returns table (id uuid, road_id text, kind text, lat double precision, lng double precision, note text,
               created_at timestamptz, expires_at timestamptz, still bigint, mine boolean)
language sql stable security definer set search_path = public as $$
  select h.id, h.road_id, h.kind, h.lat, h.lng, h.note, h.created_at, h.expires_at,
         (select count(*) from hazard_votes v where v.hazard_id = h.id and v.vote = 'still'),
         h.reporter = auth.uid()
  from road_hazards h
  where auth.uid() is not null and h.expires_at > now() and (p_road is null or h.road_id = p_road)
    and not public.is_blocked(h.reporter)
  order by h.created_at desc;
$$;
revoke all on function public.live_hazards(text) from public, anon;
grant execute on function public.live_hazards(text) to authenticated;

-- ---------------------------------------------------------------- reports

alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('post', 'comment', 'profile', 'event', 'hazard'));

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
    end if;
  end if;
  return new;
end $$;
