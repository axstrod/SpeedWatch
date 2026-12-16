-- SpeedWatch backend, migration 0008: clubs (private routes) and convoy mode.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once
-- (after 0007).
--
-- Clubs: invite-only groups. Join with a 6-character code from a member.
-- Routes shared in a club are visible to its members only.
--
-- Convoy: a live group drive. Positions are shared only with people in that
-- convoy, only while it runs. A position older than 2 minutes is hidden, and
-- every position is deleted when the convoy ends or you leave. No speeds are
-- stored. (This polls every few seconds; a realtime socket can replace the
-- polling later without changing these tables.)

-- ---------------------------------------------------------------- clubs
create table public.clubs (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 40),
  description text check (char_length(description) <= 300),
  owner uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  invite_code text not null unique,
  created_at timestamptz not null default now()
);
create table public.club_members (
  club_id uuid not null references public.clubs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  primary key (club_id, user_id)
);
create table public.club_routes (
  id uuid primary key default gen_random_uuid(),
  club_id uuid not null references public.clubs (id) on delete cascade,
  created_by uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  blurb text check (char_length(blurb) <= 300),
  route jsonb not null,
  created_at timestamptz not null default now()
);
alter table public.clubs enable row level security;
alter table public.club_members enable row level security;
alter table public.club_routes enable row level security;

create or replace function public.is_club_member(p_club uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from club_members where club_id = p_club and user_id = auth.uid())
$$;

create policy "members see their clubs" on public.clubs for select to authenticated using (is_club_member(id));
create policy "owner edits club" on public.clubs for update to authenticated using (owner = auth.uid());
create policy "owner deletes club" on public.clubs for delete to authenticated using (owner = auth.uid());
create policy "members see members" on public.club_members for select to authenticated using (is_club_member(club_id));
create policy "leave a club" on public.club_members for delete to authenticated
  using (user_id = auth.uid() or exists (select 1 from clubs c where c.id = club_id and c.owner = auth.uid()));
create policy "members see routes" on public.club_routes for select to authenticated using (is_club_member(club_id));
create policy "members share routes" on public.club_routes for insert to authenticated
  with check (is_club_member(club_id) and created_by = auth.uid());
create policy "delete own route or as owner" on public.club_routes for delete to authenticated
  using (created_by = auth.uid() or exists (select 1 from clubs c where c.id = club_id and c.owner = auth.uid()));

create or replace function public.new_code() returns text language sql volatile as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
  from generate_series(1, 6)
$$;

create or replace function public.create_club(p_name text, p_description text default null)
returns public.clubs language plpgsql security definer set search_path = public as $$
declare c clubs;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
  if (select count(*) from clubs where owner = auth.uid()) >= 10 then raise exception 'you own 10 clubs already'; end if;
  insert into clubs (name, description, owner, invite_code) values (p_name, p_description, auth.uid(), new_code()) returning * into c;
  insert into club_members (club_id, user_id, role) values (c.id, auth.uid(), 'owner');
  return c;
end $$;

create or replace function public.join_club(p_code text)
returns public.clubs language plpgsql security definer set search_path = public as $$
declare c clubs;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
  select * into c from clubs where invite_code = upper(trim(p_code));
  if not found then raise exception 'no club with that code'; end if;
  if (select count(*) from club_members where club_id = c.id) >= 200 then raise exception 'club is full'; end if;
  insert into club_members (club_id, user_id) values (c.id, auth.uid()) on conflict do nothing;
  return c;
end $$;

-- ---------------------------------------------------------------- convoy
create table public.convoys (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 40),
  leader uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  club_id uuid references public.clubs (id) on delete set null,
  code text not null unique,
  started_at timestamptz not null default now(),
  ended_at timestamptz
);
create table public.convoy_members (
  convoy_id uuid not null references public.convoys (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (convoy_id, user_id)
);
create table public.convoy_positions (
  convoy_id uuid not null references public.convoys (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  lat double precision not null,
  lng double precision not null,
  heading double precision,
  updated_at timestamptz not null default now(),
  primary key (convoy_id, user_id)
);
alter table public.convoys enable row level security;
alter table public.convoy_members enable row level security;
alter table public.convoy_positions enable row level security;

create or replace function public.in_convoy(p_convoy uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from convoy_members where convoy_id = p_convoy and user_id = auth.uid())
$$;

create policy "members see convoy" on public.convoys for select to authenticated using (in_convoy(id));
create policy "members see members" on public.convoy_members for select to authenticated using (in_convoy(convoy_id));
create policy "members see fresh positions" on public.convoy_positions for select to authenticated
  using (in_convoy(convoy_id) and updated_at > now() - interval '2 minutes');
-- Writes only through the functions below.

create or replace function public.start_convoy(p_name text, p_club uuid default null)
returns public.convoys language plpgsql security definer set search_path = public as $$
declare v convoys;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
  if p_club is not null and not is_club_member(p_club) then raise exception 'not in that club'; end if;
  -- One live convoy per leader.
  update convoys set ended_at = now() where leader = auth.uid() and ended_at is null;
  insert into convoys (name, leader, club_id, code) values (p_name, auth.uid(), p_club, new_code()) returning * into v;
  insert into convoy_members (convoy_id, user_id) values (v.id, auth.uid());
  return v;
end $$;

create or replace function public.join_convoy(p_code text)
returns public.convoys language plpgsql security definer set search_path = public as $$
declare v convoys;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
  select * into v from convoys where code = upper(trim(p_code)) and ended_at is null
    and started_at > now() - interval '12 hours';
  if not found then raise exception 'no live convoy with that code'; end if;
  if (select count(*) from convoy_members where convoy_id = v.id) >= 30 then raise exception 'convoy is full'; end if;
  insert into convoy_members (convoy_id, user_id) values (v.id, auth.uid()) on conflict do nothing;
  return v;
end $$;

create or replace function public.update_convoy_position(p_convoy uuid, p_lat double precision, p_lng double precision, p_heading double precision)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not in_convoy(p_convoy) then raise exception 'not in this convoy'; end if;
  if not exists (select 1 from convoys where id = p_convoy and ended_at is null) then raise exception 'convoy has ended'; end if;
  insert into convoy_positions (convoy_id, user_id, lat, lng, heading, updated_at)
  values (p_convoy, auth.uid(), p_lat, p_lng, p_heading, now())
  on conflict (convoy_id, user_id) do update set lat = excluded.lat, lng = excluded.lng,
    heading = excluded.heading, updated_at = now();
  -- Housekeeping: nothing stale lingers.
  delete from convoy_positions where updated_at < now() - interval '10 minutes';
end $$;

create or replace function public.leave_convoy(p_convoy uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from convoy_positions where convoy_id = p_convoy and user_id = auth.uid();
  delete from convoy_members where convoy_id = p_convoy and user_id = auth.uid();
  -- The leader leaving ends it for everyone.
  if exists (select 1 from convoys where id = p_convoy and leader = auth.uid()) then
    update convoys set ended_at = now() where id = p_convoy;
    delete from convoy_positions where convoy_id = p_convoy;
  end if;
end $$;

revoke all on function public.create_club(text, text), public.join_club(text), public.start_convoy(text, uuid),
  public.join_convoy(text), public.update_convoy_position(uuid, double precision, double precision, double precision),
  public.leave_convoy(uuid), public.is_club_member(uuid), public.in_convoy(uuid), public.new_code() from public, anon;
grant execute on function public.create_club(text, text), public.join_club(text), public.start_convoy(text, uuid),
  public.join_convoy(text), public.update_convoy_position(uuid, double precision, double precision, double precision),
  public.leave_convoy(uuid), public.is_club_member(uuid), public.in_convoy(uuid) to authenticated;
