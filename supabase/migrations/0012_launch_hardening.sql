-- SpeedWatch backend, migration 0012: launch hardening (pre-App Store audit, 2026-12-17).
-- Paste into Supabase > SQL Editor > New query, press Run. Run after 0011.
-- Safe to run twice.
--
-- What it fixes (each was checked against the live project with throwaway accounts):
--   1. Photos: any signed-in account could LIST every user's photo folder and
--      download every photo, including ones on hidden (reported) posts. Now
--      you can see your own photos, plus photos on posts, spots and builds
--      you're allowed to see (same visibility and block rules as the feed).
--   2. A post could point at somebody else's photo. Now photo_key and
--      thumb_key must be in your own folder (spots and builds already were).
--   3. Three throwaway anonymous accounts could hide anyone's post with three
--      reports. Now only reports from accounts with a handle count, and they
--      must come from at least two different networks. A report from an admin
--      (a row in public.admins) hides the item at once: that's your takedown
--      button until there's a moderation screen.
--   4. Club and convoy invite codes were 6 characters from random(), which a
--      script could guess (about a billion combinations, no attempt limit).
--      New codes are 10 characters from a cryptographic random source, and
--      existing 6-character club codes are replaced (members stay members;
--      old invite codes that were shared but not used stop working).
--   5. Club owners could rewrite any column of their club; now only the name
--      and description. Shared club routes are capped in size and count.
--   6. The crash SOS text log gets a network column, so the sos function can
--      cap texts per network and for everyone together (it was an open
--      "text any number" relay for anyone with a free anonymous account).

-- ---------------------------------------------------------------- 1. photo visibility
create index if not exists posts_photo_key on public.posts (photo_key);
create index if not exists posts_thumb_key on public.posts (thumb_key);
create index if not exists car_spots_photo_key on public.car_spots (photo_key);
create index if not exists builds_photo_key on public.builds (photo_key);

drop policy if exists "signed-in users view photos" on storage.objects;
drop policy if exists "view own photos and photos you can see" on storage.objects;
-- The subqueries run as the signed-in user, so each table's own row-level
-- security decides (visible, not blocked, or your own).
create policy "view own photos and photos you can see" on storage.objects
  for select to authenticated
  using (
    bucket_id = 'photos' and (
      (storage.foldername(name))[1] = auth.uid()::text
      or exists (select 1 from public.posts p where p.photo_key = objects.name or p.thumb_key = objects.name)
      or exists (select 1 from public.car_spots s where s.photo_key = objects.name)
      or exists (select 1 from public.builds b where b.photo_key = objects.name)
      or public.is_admin()
    )
  );

-- ---------------------------------------------------------------- 2. posts use your own photos
drop policy if exists "create own pending post" on public.posts;
create policy "create own pending post" on public.posts
  for insert to authenticated
  with check (author = auth.uid() and status = 'pending'
              and split_part(photo_key, '/', 1) = auth.uid()::text
              and (thumb_key is null or split_part(thumb_key, '/', 1) = auth.uid()::text));

-- ---------------------------------------------------------------- 3. reports that count
alter table public.reports add column if not exists ip_hash text default public.client_ip_hash();

create or replace function public.auto_hide() returns trigger
language plpgsql security definer set search_path = public as $$
declare people int; networks int; hide boolean;
begin
  select count(distinct r.reporter), count(distinct coalesce(r.ip_hash, r.reporter::text))
    into people, networks
  from reports r join profiles p on p.id = r.reporter
  where r.target_type = new.target_type and r.target_id = new.target_id;
  hide := (people >= 3 and networks >= 2)
          or exists (select 1 from admins a where a.user_id = new.reporter);
  if not hide then return new; end if;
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
  return new;
end $$;

-- ---------------------------------------------------------------- 4. unguessable invite codes
-- 10 characters from a 32-letter alphabet (no 0/O/1/I): about 10^15 codes.
-- Each character uses one byte of a fresh random UUID (gen_random_uuid is
-- cryptographically random); 256 is a multiple of 32, so there's no bias.
create or replace function public.new_code() returns text language sql volatile as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
                           1 + (get_byte(uuid_send(gen_random_uuid()), 0) % 32), 1), '')
  from generate_series(1, 10)
$$;
revoke all on function public.new_code() from public, anon, authenticated;

update public.clubs set invite_code = public.new_code() where char_length(invite_code) < 10;
-- Live convoys with old short codes: end nothing, just re-key them.
update public.convoys set code = public.new_code() where char_length(code) < 10 and ended_at is null;

-- ---------------------------------------------------------------- 5. clubs
revoke update on public.clubs from authenticated;
grant update (name, description) on public.clubs to authenticated;
drop policy if exists "owner edits club" on public.clubs;
create policy "owner edits club" on public.clubs for update to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

alter table public.club_routes drop constraint if exists club_routes_size;
alter table public.club_routes add constraint club_routes_size
  check (pg_column_size(route) <= 200000) not valid;

do $$
begin
  if to_regprocedure('public.posting_limit()') is not null then
    create index if not exists club_routes_poster_time on public.club_routes (created_by, created_at desc);
    drop trigger if exists club_routes_posting_limit on public.club_routes;
    create trigger club_routes_posting_limit before insert on public.club_routes
      for each row execute function public.posting_limit('created_by', '30', '1 day');
  end if;
end $$;

-- ---------------------------------------------------------------- 6. SOS limits
alter table public.sos_log add column if not exists ip_hash text;
alter table public.sos_log add column if not exists to_hash text;
create index if not exists sos_log_time on public.sos_log (created_at desc);
create index if not exists sos_log_ip on public.sos_log (ip_hash, created_at desc);
