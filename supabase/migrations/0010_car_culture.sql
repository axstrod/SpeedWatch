-- SpeedWatch backend, migration 0010: car culture.
--   * car_shows   : shows, Cars & Coffee and track days people submit
--                   (the app ships its own Bay Area list; these add to it).
--   * car_spots   : the shared "Spotted" feed (a photo and the car's name).
--   * builds      : shared build sheets (specs, mods, ECU tune) with a photo.
--   * build_likes : one like per person per build.
--   * spot_ai_log : how many AI car lookups each account made (rate limit for
--                   the spot-car Edge Function; only that function writes it).
-- Everything people post starts "pending" (auto-approved on the test project,
-- like posts), can be reported (3 reports hide it), and is hidden from people
-- who blocked the author. Nothing here stores a location for spots or builds.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once
-- (after 0009_road_ai).

-- ---------------------------------------------------------------- shows
create table public.car_shows (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  kind text not null check (kind in ('show', 'coffee', 'track', 'cruise')),
  name text not null check (char_length(name) between 3 and 80),
  venue text not null check (char_length(venue) between 2 and 80),
  address text check (char_length(address) <= 160),
  lat double precision not null check (lat between 32 and 42.1),
  lng double precision not null check (lng between -124.6 and -114),
  starts_at timestamptz not null,
  ends_at timestamptz,
  url text check (url ~ '^https://' and char_length(url) <= 300),
  cost text check (char_length(cost) <= 40),
  note text check (char_length(note) <= 300),
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now(),
  check (ends_at is null or ends_at >= starts_at),
  check (starts_at < now() + interval '400 days')
);
create index car_shows_when on public.car_shows (starts_at);
alter table public.car_shows enable row level security;
create policy "read visible shows, and your own" on public.car_shows for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "submit a show" on public.car_shows for insert to authenticated
  with check (author = auth.uid() and status = 'pending');
create policy "delete own show" on public.car_shows for delete to authenticated
  using (author = auth.uid() or public.is_admin());
revoke update on public.car_shows from authenticated;
create trigger car_shows_auto_approve after insert on public.car_shows
  for each row execute function public.auto_approve();

-- ---------------------------------------------------------------- spotted
create table public.car_spots (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  make text not null check (char_length(make) between 1 and 40),
  model text not null check (char_length(model) between 1 and 60),
  years text check (char_length(years) <= 20),
  rarity text not null check (rarity in ('common', 'uncommon', 'rare', 'epic', 'legendary')),
  caption text check (char_length(caption) <= 300),
  photo_key text not null,
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now()
);
create index car_spots_recent on public.car_spots (created_at desc);
alter table public.car_spots enable row level security;
create policy "read visible spots, and your own" on public.car_spots for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "share a spot" on public.car_spots for insert to authenticated
  with check (author = auth.uid() and status = 'pending'
              and (storage.foldername(photo_key))[1] = auth.uid()::text);
create policy "delete own spot" on public.car_spots for delete to authenticated
  using (author = auth.uid() or public.is_admin());
revoke update on public.car_spots from authenticated;
create trigger car_spots_auto_approve after insert on public.car_spots
  for each row execute function public.auto_approve();

-- ---------------------------------------------------------------- builds
-- sheet is the whole build sheet as the app writes it (specs, mods, tune).
-- One shared build per car per person: sharing again replaces it.
create table public.builds (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references public.profiles (id) on delete cascade,
  local_id uuid not null,
  title text not null check (char_length(title) between 2 and 80),
  make text check (char_length(make) <= 40),
  model text check (char_length(model) <= 60),
  year int check (year between 1900 and 2100),
  scene text check (char_length(scene) <= 20),
  whp int check (whp between 0 and 5000),
  sheet jsonb not null check (pg_column_size(sheet) <= 32000),
  photo_key text,
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (author, local_id)
);
create index builds_recent on public.builds (updated_at desc);
alter table public.builds enable row level security;
create policy "read visible builds, and your own" on public.builds for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "share a build" on public.builds for insert to authenticated
  with check (author = auth.uid() and status = 'pending'
              and (photo_key is null or (storage.foldername(photo_key))[1] = auth.uid()::text));
create policy "delete own build" on public.builds for delete to authenticated
  using (author = auth.uid() or public.is_admin());
revoke update on public.builds from authenticated;
create trigger builds_auto_approve after insert on public.builds
  for each row execute function public.auto_approve();

create table public.build_likes (
  build_id uuid not null references public.builds (id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (build_id, user_id)
);
alter table public.build_likes enable row level security;
create policy "read likes" on public.build_likes for select to authenticated using (true);
create policy "like" on public.build_likes for insert to authenticated with check (user_id = auth.uid());
create policy "unlike" on public.build_likes for delete to authenticated using (user_id = auth.uid());

-- Re-sharing a build replaces the old copy (and its moderation state).
create or replace function public.share_build(p_local_id uuid, p_title text, p_make text, p_model text,
                                              p_year int, p_scene text, p_whp int, p_sheet jsonb, p_photo_key text)
returns uuid language plpgsql security definer set search_path = public as $$
declare new_id uuid;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from profiles where id = auth.uid()) then raise exception 'pick a handle first'; end if;
  if p_photo_key is not null and split_part(p_photo_key, '/', 1) <> auth.uid()::text then
    raise exception 'photo must be in your folder';
  end if;
  if (select count(*) from builds where author = auth.uid()) >= 20
     and not exists (select 1 from builds where author = auth.uid() and local_id = p_local_id) then
    raise exception 'you have 20 shared builds already';
  end if;
  delete from builds where author = auth.uid() and local_id = p_local_id;
  insert into builds (author, local_id, title, make, model, year, scene, whp, sheet, photo_key)
  values (auth.uid(), p_local_id, p_title, p_make, p_model, p_year, p_scene, p_whp, p_sheet, p_photo_key)
  returning id into new_id;
  return new_id;
end $$;
revoke all on function public.share_build(uuid, text, text, text, int, text, int, jsonb, text) from public, anon;
grant execute on function public.share_build(uuid, text, text, text, int, text, int, jsonb, text) to authenticated;

-- ---------------------------------------------------------------- AI lookups
create table public.spot_ai_log (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  ok boolean not null,
  created_at timestamptz not null default now()
);
create index spot_ai_log_user on public.spot_ai_log (user_id, created_at desc);
alter table public.spot_ai_log enable row level security;
-- No policies: only the spot-car Edge Function (service role) reads or writes it.

-- ---------------------------------------------------------------- reports
alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('post', 'comment', 'profile', 'event', 'hazard', 'ride', 'trail_post', 'show', 'spot', 'build'));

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
    elsif new.target_type = 'show' then
      update car_shows set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'spot' then
      update car_spots set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'build' then
      update builds set status = 'hidden' where id = new.target_id;
    end if;
  end if;
  return new;
end $$;

revoke all on public.car_shows, public.car_spots, public.builds, public.build_likes, public.spot_ai_log from anon;
