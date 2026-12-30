-- CurveCrew backend, migration 0023: convoy invite links.
--   * A convoy's code is also its link: https://curvecrew.com/join#CODE.
--     The leader picks how long it works (up to 7 days), can turn it off, or
--     swap it for a new one. Turning it off also stops the typed code.
--   * Private (the default): only people with the link or code can join.
--     "Ask me first" makes them wait until the leader lets them in.
--   * Public: the convoy is also listed in the app for as long as the link
--     works. People from the list ALWAYS wait for the leader, because joining
--     shows you everyone's live position. The list never says where anyone is;
--     the leader can type a rough area.
--   * The leader can remove someone, which also changes the link.
--   * People who blocked each other can't join each other's convoys through
--     the leader, and never see each other's position in one.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
-- Only adds things. Apps from before this keep working. Needs 0008, 0012,
-- 0017 and 0021.

-- Null means the old rule: 12 hours from the start. The default is set apart
-- from the column so convoys from before today don't come back to life.
alter table public.convoys add column if not exists invite_expires_at timestamptz;
alter table public.convoys alter column invite_expires_at set default (now() + interval '12 hours');
alter table public.convoys add column if not exists is_public boolean not null default false;
alter table public.convoys add column if not exists ask_first boolean not null default false;
alter table public.convoys add column if not exists area text check (char_length(area) <= 60);
-- Set by reports: a hidden convoy still runs, but can't be listed.
alter table public.convoys add column if not exists hidden boolean not null default false;
create index if not exists convoys_public on public.convoys (started_at desc) where is_public and ended_at is null;

drop trigger if exists convoys_content_filter on public.convoys;
create trigger convoys_content_filter before insert or update of name, area on public.convoys
  for each row execute function public.content_filter('name', 'area');

-- People who asked, and people who may not come back.
create table if not exists public.convoy_requests (
  convoy_id uuid not null references public.convoys (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'approved', 'declined', 'removed')),
  created_at timestamptz not null default now(),
  primary key (convoy_id, user_id)
);
create index if not exists convoy_requests_user_time on public.convoy_requests (user_id, created_at desc);
-- No policies: only the functions below.
alter table public.convoy_requests enable row level security;
revoke all on public.convoy_requests from anon, authenticated;
drop trigger if exists convoy_requests_posting_limit on public.convoy_requests;
create trigger convoy_requests_posting_limit before insert on public.convoy_requests
  for each row execute function public.posting_limit('user_id', '30', '1 day');

-- ---------------------------------------------------------------- helpers
create or replace function public.convoy_open(v public.convoys) returns boolean
language sql stable set search_path = public as $$
  select v.ended_at is null and coalesce(v.invite_expires_at, v.started_at + interval '12 hours') > now()
$$;
revoke all on function public.convoy_open(public.convoys) from public, anon, authenticated;

-- Same convoy, and neither blocked the other. Used by the position rule.
create or replace function public.sees_in_convoy(p_convoy uuid, p_user uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.in_convoy(p_convoy) and (p_user = auth.uid() or not public.block_between(p_user))
$$;
revoke all on function public.sees_in_convoy(uuid, uuid) from public, anon;
grant execute on function public.sees_in_convoy(uuid, uuid) to authenticated;
drop policy if exists "members see fresh positions" on public.convoy_positions;
create policy "members see fresh positions" on public.convoy_positions for select to authenticated
  using (updated_at > now() - interval '2 minutes' and public.sees_in_convoy(convoy_id, user_id));

-- ---------------------------------------------------------------- the link
-- What a link shows before you join, in the app and on the web page. Works
-- without an account. Null when the link is wrong, off or too old. No places.
create or replace function public.convoy_invite(p_code text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('name', v.name, 'leader', p.handle, 'area', v.area, 'ask_first', v.ask_first,
           'drivers', (select count(*) from convoy_members m where m.convoy_id = v.id),
           'expires_at', coalesce(v.invite_expires_at, v.started_at + interval '12 hours'))
  from convoys v join profiles p on p.id = v.leader
  where v.code = upper(btrim(p_code)) and public.convoy_open(v) and not public.block_between(v.leader)
$$;

-- Joins, or asks to. Give the code from a link, or the id from the public list.
-- Safe to call again: that's how a waiting phone finds out it was let in.
create or replace function public.enter_convoy(p_code text default null, p_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); v convoys; r text; wait boolean;
begin
  if me is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = me) then raise exception 'pick a handle first'; end if;
  if p_code is not null then
    select * into v from convoys where code = upper(btrim(p_code)) for update;
  else
    select * into v from convoys where id = p_id for update;
  end if;
  if v.id is null or v.ended_at is not null then raise exception 'this convoy has ended or the link was changed'; end if;
  if exists (select 1 from convoy_members where convoy_id = v.id and user_id = me) then
    return jsonb_build_object('status', 'joined', 'convoy', to_jsonb(v));
  end if;
  select status into r from convoy_requests where convoy_id = v.id and user_id = me;
  if r in ('declined', 'removed') then raise exception 'the leader didn''t let you in'; end if;
  if public.block_between(v.leader) or not public.convoy_open(v) or (p_code is null and (not v.is_public or v.hidden)) then
    raise exception 'this invite has expired or was turned off';
  end if;
  wait := v.ask_first or p_code is null;
  if wait then
    if r is null then insert into convoy_requests (convoy_id, user_id) values (v.id, me); end if;
    -- The code stays with the people who are in.
    return jsonb_build_object('status', 'waiting', 'id', v.id, 'name', v.name);
  end if;
  if (select count(*) from convoy_members where convoy_id = v.id) >= 30 then raise exception 'convoy is full'; end if;
  insert into convoy_members (convoy_id, user_id) values (v.id, me);
  delete from convoy_requests where convoy_id = v.id and user_id = me;
  return jsonb_build_object('status', 'joined', 'convoy', to_jsonb(v));
end $$;

-- Apps from before this migration.
create or replace function public.join_convoy(p_code text)
returns public.convoys language plpgsql security definer set search_path = public as $$
declare v convoys;
begin
  if (public.enter_convoy(p_code) ->> 'status') <> 'joined' then
    raise exception 'update CurveCrew to ask to join this convoy';
  end if;
  select * into v from convoys where code = upper(btrim(p_code));
  return v;
end $$;

-- ---------------------------------------------------------------- the leader's controls
-- Leave out what stays the same. p_hours counts from now; 0 turns the link off.
create or replace function public.set_convoy_invite(p_convoy uuid, p_hours int default null, p_public boolean default null,
                                                    p_ask_first boolean default null, p_area text default null,
                                                    p_new_link boolean default false)
returns public.convoys language plpgsql security definer set search_path = public as $$
declare v convoys;
begin
  select * into v from convoys where id = p_convoy and leader = auth.uid() and ended_at is null for update;
  if v.id is null then raise exception 'only the leader of a running convoy can change its link'; end if;
  if p_hours is not null and p_hours not between 0 and 168 then raise exception 'a link can work for up to 7 days'; end if;
  if p_public and v.hidden then raise exception 'this convoy was reported, so it can''t be public'; end if;
  update convoys set
    invite_expires_at = case when p_hours is null then invite_expires_at else now() + make_interval(hours => p_hours) end,
    is_public = coalesce(p_public, is_public),
    ask_first = coalesce(p_ask_first, ask_first),
    area = case when p_area is null then area else nullif(btrim(p_area), '') end,
    code = case when p_new_link then public.new_code() else code end
  where id = v.id returning * into v;
  return v;
end $$;

create or replace function public.convoy_waiting(p_convoy uuid)
returns table (user_id uuid, handle text, car text, asked_at timestamptz)
language sql stable security definer set search_path = public as $$
  select r.user_id, p.handle, p.car, r.created_at
  from convoy_requests r join profiles p on p.id = r.user_id join convoys v on v.id = r.convoy_id
  where r.convoy_id = p_convoy and v.leader = auth.uid() and r.status = 'pending' and not public.block_between(r.user_id)
  order by r.created_at limit 50
$$;

create or replace function public.answer_convoy_request(p_convoy uuid, p_user uuid, p_yes boolean)
returns void language plpgsql security definer set search_path = public as $$
declare v convoys;
begin
  select * into v from convoys where id = p_convoy and leader = auth.uid() and ended_at is null for update;
  if v.id is null then raise exception 'only the leader can let people in'; end if;
  -- They may have changed their mind.
  if not exists (select 1 from convoy_requests where convoy_id = v.id and user_id = p_user and status = 'pending') then return; end if;
  if p_yes then
    if (select count(*) from convoy_members where convoy_id = v.id) >= 30 then raise exception 'convoy is full'; end if;
    insert into convoy_members (convoy_id, user_id) values (v.id, p_user) on conflict do nothing;
  end if;
  update convoy_requests set status = case when p_yes then 'approved' else 'declined' end
    where convoy_id = v.id and user_id = p_user;
end $$;

-- Takes someone out for good. They know the old link, so it changes too.
create or replace function public.remove_convoy_member(p_convoy uuid, p_user uuid)
returns public.convoys language plpgsql security definer set search_path = public as $$
declare v convoys;
begin
  select * into v from convoys where id = p_convoy and leader = auth.uid() and ended_at is null for update;
  if v.id is null or p_user = auth.uid() then raise exception 'only the leader can remove people'; end if;
  if not exists (select 1 from convoy_members where convoy_id = v.id and user_id = p_user) then return v; end if;
  delete from convoy_positions where convoy_id = v.id and user_id = p_user;
  delete from convoy_members where convoy_id = v.id and user_id = p_user;
  delete from convoy_requests where convoy_id = v.id and user_id = p_user;
  insert into convoy_requests (convoy_id, user_id, status, created_at) values (v.id, p_user, 'removed', now() - interval '2 days');
  update convoys set code = public.new_code() where id = v.id returning * into v;
  return v;
end $$;

-- ---------------------------------------------------------------- members
-- Stops sharing without leaving, so a link sent the night before keeps working.
create or replace function public.pause_convoy(p_convoy uuid) returns void
language sql security definer set search_path = public as $$
  delete from convoy_positions where convoy_id = p_convoy and user_id = auth.uid()
$$;

-- Takes back a request, or forgets an approval after leaving. A "no" stays.
create or replace function public.cancel_convoy_request(p_convoy uuid) returns void
language sql security definer set search_path = public as $$
  delete from convoy_requests where convoy_id = p_convoy and user_id = auth.uid() and status in ('pending', 'approved')
$$;

create or replace function public.leave_convoy(p_convoy uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from convoy_positions where convoy_id = p_convoy and user_id = auth.uid();
  delete from convoy_members where convoy_id = p_convoy and user_id = auth.uid();
  perform public.cancel_convoy_request(p_convoy);
  -- The leader leaving ends it for everyone.
  if exists (select 1 from convoys where id = p_convoy and leader = auth.uid()) then
    update convoys set ended_at = now() where id = p_convoy;
    delete from convoy_positions where convoy_id = p_convoy;
    delete from convoy_requests where convoy_id = p_convoy;
  end if;
end $$;

-- ---------------------------------------------------------------- the public list
create or replace function public.public_convoys()
returns table (id uuid, name text, leader uuid, handle text, car text, area text, drivers bigint,
               started_at timestamptz, expires_at timestamptz, waiting boolean)
language sql stable security definer set search_path = public as $$
  select v.id, v.name, v.leader, p.handle, p.car, v.area,
         (select count(*) from convoy_members m where m.convoy_id = v.id), v.started_at, v.invite_expires_at,
         r.status is not distinct from 'pending'
  from convoys v join profiles p on p.id = v.leader
  left join convoy_requests r on r.convoy_id = v.id and r.user_id = auth.uid()
  where auth.uid() is not null and v.is_public and not v.hidden and public.convoy_open(v)
    and not public.block_between(v.leader)
    and r.status is distinct from 'removed' and r.status is distinct from 'declined'
    and not exists (select 1 from convoy_members m where m.convoy_id = v.id and m.user_id = auth.uid())
  order by v.started_at desc limit 50
$$;

-- ---------------------------------------------------------------- reporting
alter table public.reports drop constraint if exists reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('post', 'comment', 'profile', 'event', 'hazard', 'ride', 'trail_post', 'show', 'spot', 'build', 'course', 'convoy'));

-- Same rule as 0012: 3 people on 2 networks, or one admin.
create or replace function public.auto_hide_convoy() returns trigger
language plpgsql security definer set search_path = public as $$
declare people int; networks int;
begin
  select count(distinct r.reporter), count(distinct coalesce(r.ip_hash, r.reporter::text))
    into people, networks
  from reports r join profiles p on p.id = r.reporter
  where r.target_type = 'convoy' and r.target_id = new.target_id;
  if (people >= 3 and networks >= 2) or exists (select 1 from admins a where a.user_id = new.reporter) then
    update convoys set hidden = true, is_public = false where id = new.target_id;
  end if;
  return new;
end $$;
revoke all on function public.auto_hide_convoy() from public, anon, authenticated;
drop trigger if exists reports_auto_hide_convoy on public.reports;
create trigger reports_auto_hide_convoy after insert on public.reports
  for each row when (new.target_type = 'convoy') execute function public.auto_hide_convoy();

do $$
declare f text;
begin
  foreach f in array array['enter_convoy(text, uuid)', 'join_convoy(text)', 'set_convoy_invite(uuid, int, boolean, boolean, text, boolean)',
                           'convoy_waiting(uuid)', 'answer_convoy_request(uuid, uuid, boolean)', 'remove_convoy_member(uuid, uuid)',
                           'pause_convoy(uuid)', 'cancel_convoy_request(uuid)', 'leave_convoy(uuid)', 'public_convoys()'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
-- The web page asks this without an account.
revoke all on function public.convoy_invite(text) from public;
grant execute on function public.convoy_invite(text) to anon, authenticated;
