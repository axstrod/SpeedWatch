-- CurveCrew backend, migration 0024: the photo feed.
--   * posts can go to the feed without a spot or road, with a car, a scene
--     and a road name. Likes and comments use the tables from 0001.
--   * Nobody else sees a feed photo until it has been checked, by AI (the
--     photo-check Edge Function) or by John when the poster said no to AI.
--   * One nudity report hides a photo or comment until John decides (US law
--     gives 48 hours to take down intimate images). Other reasons keep the
--     rule from 0012: 3 people on 2 networks.
--   * A review queue for admins: keep, remove, or remove and ban.
--   * A daily cap on feed pages, and an off switch, so feed photos can't use
--     up the download allowance the rest of the app shares.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
-- Only adds things. Apps from before this post to spots and roads as they did;
-- those photos stay on their spot or road page and never enter the feed,
-- because nobody checked them. Needs 0012, 0017, 0021 and 0023.

-- ---------------------------------------------------------------- posts
alter table public.posts add column if not exists car text check (char_length(car) <= 60);
alter table public.posts add column if not exists scene text
  check (scene in ('jdm', 'euro', 'muscle', 'exotics', 'trucks', 'bikes', 'canyon', 'classics'));
alter table public.posts add column if not exists road_name text check (char_length(road_name) <= 80);
-- Who checks it before others see it. Null: posted by an app from before 1.3.
alter table public.posts add column if not exists check_by text check (check_by in ('ai', 'person'));
-- Set when it passed. The feed shows nothing without it.
alter table public.posts add column if not exists checked_at timestamptz;
alter table public.posts drop constraint if exists posts_check;
alter table public.posts add constraint posts_check
  check (spot_id is not null or road_id is not null or check_by is not null);
create index if not exists posts_feed on public.posts (created_at desc) where status = 'visible' and checked_at is not null;
create index if not exists posts_waiting on public.posts (created_at) where status = 'pending';

drop trigger if exists posts_content_filter on public.posts;
create trigger posts_content_filter before insert or update of caption, car, road_name on public.posts
  for each row execute function public.content_filter('caption', 'car', 'road_name');

-- The server sets the time: a made-up one could pin a post to the top or slip
-- past the posting limit. ("a_" runs before the other triggers.)
create or replace function public.server_time() returns trigger
language plpgsql set search_path = public as $$
begin new.created_at := now(); return new; end $$;
revoke all on function public.server_time() from public, anon, authenticated;
drop trigger if exists a_posts_time on public.posts;
create trigger a_posts_time before insert on public.posts for each row execute function public.server_time();
drop trigger if exists a_comments_time on public.comments;
create trigger a_comments_time before insert on public.comments for each row execute function public.server_time();
drop trigger if exists a_reports_time on public.reports;
create trigger a_reports_time before insert on public.reports for each row execute function public.server_time();

-- Auto-approve only what old apps post; everything else waits for its check.
drop trigger if exists posts_auto_approve on public.posts;
create trigger posts_auto_approve after insert on public.posts
  for each row when (new.check_by is null) execute function public.auto_approve();

drop policy if exists "create own pending post" on public.posts;
create policy "create own pending post" on public.posts
  for insert to authenticated
  with check (author = auth.uid() and status = 'pending' and checked_at is null
              and split_part(photo_key, '/', 1) = auth.uid()::text
              and (thumb_key is null or split_part(thumb_key, '/', 1) = auth.uid()::text));

-- ---------------------------------------------------------------- bans
create table if not exists public.bans (
  user_id uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.bans enable row level security;   -- no policies
revoke all on public.bans from anon, authenticated;

create or replace function public.refuse_banned() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from bans where user_id = auth.uid()) then
    raise exception 'This account can''t post because it broke the community rules. Questions: support@curvecrew.com';
  end if;
  return new;
end $$;
revoke all on function public.refuse_banned() from public, anon, authenticated;
do $$
declare t text;
begin
  foreach t in array array['posts', 'comments', 'reactions', 'car_spots', 'builds', 'car_shows', 'meet_events',
                           'trail_posts', 'bike_rides', 'road_hazards', 'clubs', 'club_routes', 'convoys', 'courses'] loop
    if to_regclass('public.' || t) is null then continue; end if;
    execute format('drop trigger if exists %I on public.%I', 'a_' || t || '_banned', t);
    execute format('create trigger %I before insert on public.%I for each row execute function public.refuse_banned()',
                   'a_' || t || '_banned', t);
  end loop;
end $$;

-- ---------------------------------------------------------------- the check
create table if not exists public.photo_checks (
  post_id uuid primary key references public.posts (id) on delete cascade,
  tries int not null default 0,
  last_try timestamptz,
  verdict text check (verdict in ('allow', 'review', 'block', 'illegal')),
  reason text check (char_length(reason) <= 200),
  sha256 text
);
create index if not exists photo_checks_sha on public.photo_checks (sha256);
-- Exact copies of removed photos are refused.
create table if not exists public.removed_photos (sha256 text primary key, created_at timestamptz not null default now());
-- Photos that must be kept for a report to NCMEC (18 U.S.C. 2258A). Outlives
-- the post and the account; nobody can delete the file through the app.
create table if not exists public.photo_holds (
  photo_key text primary key, author uuid, post_id uuid, created_at timestamptz not null default now(), reported_at timestamptz
);
alter table public.photo_checks enable row level security;   -- no policies on any of these
alter table public.removed_photos enable row level security;
alter table public.photo_holds enable row level security;
revoke all on public.photo_checks, public.removed_photos, public.photo_holds from anon, authenticated;

-- Hands one waiting post to the checker, once at a time, at most 4 tries, and
-- at most p_daily tries a day for everyone (the cap on the AI bill).
create or replace function public.claim_photo_check(p_post uuid, p_daily int default 1500)
returns table (post_id uuid, photo_key text, caption text)
language plpgsql security definer set search_path = public as $$
begin
  perform pg_advisory_xact_lock(hashtext('photo_checks'));
  if (select coalesce(sum(c.tries), 0) from photo_checks c where c.last_try > now() - interval '1 day') >= p_daily then return; end if;
  if not exists (select 1 from posts p where p.id = p_post and p.status = 'pending' and p.check_by = 'ai') then return; end if;
  insert into photo_checks as c (post_id, tries, last_try) values (p_post, 1, now())
    on conflict on constraint photo_checks_pkey do update set tries = c.tries + 1, last_try = now()
    where c.verdict is null and c.tries < 4 and c.last_try < now() - interval '45 seconds';
  if not found then return; end if;
  return query select p.id, p.photo_key, p.caption from posts p where p.id = p_post;
end $$;

create or replace function public.finish_photo_check(p_post uuid, p_verdict text, p_reason text, p_sha text)
returns text language plpgsql security definer set search_path = public as $$
declare v text := p_verdict; r text := left(p_reason, 200);
begin
  if p_sha is not null and exists (select 1 from removed_photos where sha256 = p_sha) then
    v := 'block'; r := 'This photo was removed before.';
  end if;
  update photo_checks set verdict = v, reason = r, sha256 = p_sha where post_id = p_post and verdict is null;
  if not found then return null; end if;
  if v = 'allow' then
    update posts set status = 'visible', checked_at = now() where id = p_post and status = 'pending';
  elsif v in ('block', 'illegal') then
    update posts set status = 'hidden' where id = p_post;
  end if;
  if v = 'illegal' then
    insert into photo_holds (photo_key, author, post_id)
      select k, p.author, p.id from posts p, unnest(array[p.photo_key, p.thumb_key]) k where p.id = p_post and k is not null
      on conflict do nothing;
  end if;
  return v;
end $$;

-- Posts whose check never finished (the phone lost signal, the AI was down).
create or replace function public.stuck_photo_checks(p_limit int default 3) returns setof uuid
language sql stable security definer set search_path = public as $$
  select p.id from posts p left join photo_checks c on c.post_id = p.id
  where p.status = 'pending' and p.check_by = 'ai' and c.verdict is null and coalesce(c.tries, 0) < 4
    and coalesce(c.last_try, p.created_at) < now() - interval '1 minute'
  order by p.created_at limit p_limit
$$;
revoke all on function public.claim_photo_check(uuid, int) from public, anon, authenticated;
revoke all on function public.finish_photo_check(uuid, text, text, text) from public, anon, authenticated;
revoke all on function public.stuck_photo_checks(int) from public, anon, authenticated;
grant execute on function public.claim_photo_check(uuid, int) to service_role;
grant execute on function public.finish_photo_check(uuid, text, text, text) to service_role;
grant execute on function public.stuck_photo_checks(int) to service_role;

-- ---------------------------------------------------------------- photo files
-- Once a photo is on a post its file can't be swapped for another one, and a
-- held photo can't be deleted.
create or replace function public.photo_in_use(p_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from posts where photo_key = p_key or thumb_key = p_key)
      or exists (select 1 from photo_holds where photo_key = p_key)
$$;
create or replace function public.photo_held(p_key text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from photo_holds where photo_key = p_key)
$$;
revoke all on function public.photo_in_use(text) from public, anon;
revoke all on function public.photo_held(text) from public, anon;
grant execute on function public.photo_in_use(text) to authenticated;
grant execute on function public.photo_held(text) to authenticated;

drop policy if exists "upload into own folder" on storage.objects;
create policy "upload into own folder" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text and not public.photo_in_use(name));
drop policy if exists "delete own photos" on storage.objects;
create policy "delete own photos" on storage.objects
  for delete to authenticated
  using (bucket_id = 'photos' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin())
         and not public.photo_held(name));

-- ---------------------------------------------------------------- comments and likes
-- Only on posts you can see, and not where either of you blocked the other.
create or replace function public.can_join_post(p_post uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from posts p where p.id = p_post
                 and (p.author = auth.uid() or (p.status = 'visible' and not public.block_between(p.author))))
$$;
create or replace function public.owns_post(p_post uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from posts where id = p_post and author = auth.uid())
$$;
revoke all on function public.can_join_post(uuid) from public, anon;
revoke all on function public.owns_post(uuid) from public, anon;
grant execute on function public.can_join_post(uuid) to authenticated;
grant execute on function public.owns_post(uuid) to authenticated;

drop policy if exists "create own pending comment" on public.comments;
create policy "create own pending comment" on public.comments
  for insert to authenticated with check (author = auth.uid() and status = 'pending' and public.can_join_post(post_id));
drop policy if exists "delete own comment" on public.comments;
create policy "delete own comment" on public.comments
  for delete to authenticated using (author = auth.uid() or public.is_admin() or public.owns_post(post_id));
drop policy if exists "react" on public.reactions;
create policy "react" on public.reactions
  for insert to authenticated with check (user_id = auth.uid() and public.can_join_post(post_id));

-- ---------------------------------------------------------------- the feed
insert into public.app_settings values ('feed_on', 'true'), ('feed_pages_per_day', '40') on conflict (key) do nothing;

create table if not exists public.feed_use (
  day date not null default current_date,
  user_id uuid not null references auth.users (id) on delete cascade,
  pages int not null default 1,
  primary key (day, user_id)
);
alter table public.feed_use enable row level security;   -- no policies
revoke all on public.feed_use from anon, authenticated;

-- Ten posts, newest first (never ranked). p_before is the last post's time.
-- Your first page of the day and every older page count toward the cap;
-- pulling to refresh doesn't, because the phone keeps photos it already has.
create or replace function public.feed(p_before timestamptz default null, p_scene text default null, p_author uuid default null)
returns table (id uuid, author uuid, handle text, car text, scene text, spot_id text, road_id text, road_name text,
               caption text, photo_key text, thumb_key text, status public.mod_status, blocked boolean, created_at timestamptz,
               likes bigint, liked boolean, comments bigint)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
declare used bigint; counts boolean; cap int;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if (select value from app_settings where key = 'feed_on') is distinct from 'true' then
    raise exception 'The feed is off right now.' using hint = 'feed_off';
  end if;
  if not public.is_admin() then
    counts := p_before is not null or not exists (select 1 from feed_use where day = current_date and user_id = auth.uid());
    if counts then
      cap := (select value::int from app_settings where key = 'feed_pages_per_day');
      select coalesce(sum(pages), 0) into used from feed_use where day = current_date;
      if used >= cap then
        raise exception 'The feed has shown all the photos it can today. It''s back tomorrow.' using hint = 'feed_full';
      end if;
      insert into feed_use as f (day, user_id) values (current_date, auth.uid())
        on conflict (day, user_id) do update set pages = f.pages + 1;
      delete from feed_use where day < current_date - 31;
    end if;
  end if;
  return query
    select p.id, p.author, pr.handle, coalesce(p.car, pr.car), p.scene, p.spot_id, p.road_id, p.road_name,
           p.caption, p.photo_key, p.thumb_key, p.status,
           exists (select 1 from photo_checks c where c.post_id = p.id and c.verdict in ('block', 'illegal')), p.created_at,
           (select count(distinct r.user_id) from reactions r where r.post_id = p.id),
           exists (select 1 from reactions r where r.post_id = p.id and r.user_id = auth.uid()),
           (select count(*) from comments c where c.post_id = p.id and c.status = 'visible' and not public.is_blocked(c.author))
    from posts p join profiles pr on pr.id = p.author
    where (p_before is null or p.created_at < p_before)
      and (p_scene is null or p.scene = p_scene)
      and (p_author is null or p.author = p_author)
      and ((p.status = 'visible' and p.checked_at is not null and not public.block_between(p.author))
           or (p.author = auth.uid() and p.check_by is not null))
    order by p.created_at desc limit 10;
end $$;
revoke all on function public.feed(timestamptz, text, uuid) from public, anon;
grant execute on function public.feed(timestamptz, text, uuid) to authenticated;

-- ---------------------------------------------------------------- reports
create table if not exists public.review_log (
  id bigint generated always as identity primary key,
  target_type text not null, target_id uuid not null, action text not null, author uuid,
  admin uuid, reasons text[], created_at timestamptz not null default now()
);
create index if not exists review_log_target on public.review_log (target_type, target_id);
alter table public.review_log enable row level security;   -- no policies
revoke all on public.review_log from anon, authenticated;

-- One nudity report from an account with a handle hides a photo or comment at
-- once, unless John already looked and kept it. 3 a day per reporter, so it
-- can't be used to clear out someone's page.
create or replace function public.hide_on_nudity_report() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from profiles where id = new.reporter)
     or exists (select 1 from review_log l where l.target_type = new.target_type and l.target_id = new.target_id and l.action = 'keep')
     or (select count(*) from reports r where r.reporter = new.reporter and r.reason = 'nudity'
           and r.created_at > now() - interval '1 day') > 3 then
    return new;
  end if;
  case new.target_type
    when 'post' then update posts set status = 'hidden' where id = new.target_id;
    when 'comment' then update comments set status = 'hidden' where id = new.target_id;
    when 'spot' then update car_spots set status = 'hidden' where id = new.target_id;
    when 'build' then update builds set status = 'hidden' where id = new.target_id;
    else null;
  end case;
  return new;
end $$;
revoke all on function public.hide_on_nudity_report() from public, anon, authenticated;
drop trigger if exists reports_hide_nudity on public.reports;
create trigger reports_hide_nudity after insert on public.reports
  for each row when (new.reason = 'nudity') execute function public.hide_on_nudity_report();

-- ---------------------------------------------------------------- John's review queue
create or replace function public.review_table(p_type text) returns text
language sql immutable set search_path = public as $$
  select case p_type when 'post' then 'posts' when 'comment' then 'comments' when 'spot' then 'car_spots'
    when 'build' then 'builds' when 'event' then 'meet_events' when 'show' then 'car_shows' when 'ride' then 'bike_rides'
    when 'trail_post' then 'trail_posts' when 'course' then 'courses' end
$$;
revoke all on function public.review_table(text) from public, anon, authenticated;

-- Everything waiting for a person: reported things, photos the AI wasn't sure
-- about or couldn't check, and photos whose poster said no to AI.
create or replace function public.review_queue()
returns table (target_type text, target_id uuid, author uuid, handle text, body text, photo_key text, status text,
               reasons text[], reporters bigint, note text, since timestamptz, illegal boolean)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare r record; j jsonb; t text;
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  return query
    select 'post', p.id, p.author, pr.handle, p.caption, case when c.verdict = 'illegal' then null else p.photo_key end, p.status::text,
           array[]::text[], 0::bigint,
           case when p.check_by = 'person' then 'Asked for a person to check it'
                when c.verdict is null then 'The AI check didn''t work'
                else c.reason end, p.created_at, c.verdict is not distinct from 'illegal'
    from posts p join profiles pr on pr.id = p.author left join photo_checks c on c.post_id = p.id
    where not exists (select 1 from reports x where x.target_type = 'post' and x.target_id = p.id)
      and ((p.status = 'pending' and (p.check_by = 'person' or c.verdict = 'review' or (c.verdict is null and c.tries >= 4)
                                      or (p.check_by = 'ai' and c.verdict is null and p.created_at < now() - interval '1 hour')))
           or (c.verdict = 'illegal' and exists (select 1 from photo_holds h where h.post_id = p.id and h.reported_at is null)));
  for r in select x.target_type as tt, x.target_id as ti, array_agg(distinct x.reason) as rs, count(*) as n, min(x.created_at) as at
           from reports x group by 1, 2 loop
    t := public.review_table(r.tt);
    if t is null then continue; end if;
    execute format('select to_jsonb(x) from public.%I x where id = $1', t) into j using r.ti;
    if j is null then continue; end if;
    return query select r.tt, r.ti, (j ->> 'author')::uuid, (select pr.handle from profiles pr where pr.id = (j ->> 'author')::uuid),
      coalesce(j ->> 'caption', j ->> 'body', j ->> 'title', j ->> 'name', concat_ws(' ', j ->> 'make', j ->> 'model')),
      j ->> 'photo_key', j ->> 'status', r.rs, r.n, null::text, r.at, false;
  end loop;
end $$;
revoke all on function public.review_queue() from public, anon;
grant execute on function public.review_queue() to authenticated;

-- 0 for everyone who isn't an admin, so the app can ask without a fuss.
create or replace function public.review_waiting() returns int
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then return 0; end if;
  return (select count(*) from public.review_queue());
end $$;
revoke all on function public.review_waiting() from public, anon;
grant execute on function public.review_waiting() to authenticated;

-- keep, remove, or ban (which also removes). Returns the photo files the app
-- should delete next; the database can't delete files itself.
create or replace function public.review_decide(p_type text, p_id uuid, p_action text) returns text[]
language plpgsql security definer set search_path = public as $$
declare t text := public.review_table(p_type); who uuid; keys text[] := '{}'; sha text; x record;
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  if t is null or p_action not in ('keep', 'remove', 'ban') then raise exception 'unknown choice'; end if;
  execute format('select author from public.%I where id = $1', t) into who using p_id;
  if who is null then return keys; end if;
  if p_action = 'ban' and exists (select 1 from admins where user_id = who) then raise exception 'that is an admin account'; end if;
  insert into review_log (target_type, target_id, action, author, admin, reasons)
    values (p_type, p_id, p_action, who, auth.uid(),
            (select array_agg(distinct reason) from reports where target_type = p_type and target_id = p_id));
  delete from reports where target_type = p_type and target_id = p_id;
  if p_action = 'keep' then
    if p_type = 'post' then
      if exists (select 1 from photo_checks where post_id = p_id and verdict = 'illegal') then
        raise exception 'this one can''t be kept';
      end if;
      update posts set status = 'visible', checked_at = coalesce(checked_at, now()) where id = p_id;
    else
      execute format('update public.%I set status = ''visible'' where id = $1', t) using p_id;
    end if;
    return keys;
  end if;
  if p_type = 'post' then
    select sha256 into sha from photo_checks where post_id = p_id;
    if sha is not null then insert into removed_photos (sha256) values (sha) on conflict do nothing; end if;
    for x in delete from posts p where p.id = p_id
             or (sha is not null and p.id in (select post_id from photo_checks where sha256 = sha))
             returning p.photo_key, p.thumb_key loop
      keys := keys || array_remove(array[x.photo_key, x.thumb_key], null);
    end loop;
  elsif p_type in ('spot', 'build') then
    execute format('delete from public.%I where id = $1 returning array_remove(array[photo_key], null)', t) into keys using p_id;
  else
    execute format('delete from public.%I where id = $1', t) using p_id;
  end if;
  if p_action = 'ban' then
    insert into bans (user_id) values (who) on conflict do nothing;
    update posts set status = 'hidden' where author = who;
    update comments set status = 'hidden' where author = who;
    update car_spots set status = 'hidden' where author = who;
    update builds set status = 'hidden' where author = who;
  end if;
  -- Held photos stay: they are evidence for the report.
  return (select coalesce(array_agg(k), '{}') from unnest(keys) k where not public.photo_held(k));
end $$;
revoke all on function public.review_decide(text, uuid, text) from public, anon;
grant execute on function public.review_decide(text, uuid, text) to authenticated;

-- John filed the report at report.cybertip.org: take the item off the list.
create or replace function public.review_reported(p_post uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  update photo_holds set reported_at = now() where post_id = p_post;
end $$;
revoke all on function public.review_reported(uuid) from public, anon;
grant execute on function public.review_reported(uuid) to authenticated;

create or replace function public.set_feed(p_on boolean, p_pages_per_day int) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  if p_pages_per_day not between 0 and 1000000 then raise exception 'pages must be 0 to 1000000'; end if;
  update app_settings set value = p_on::text where key = 'feed_on';
  update app_settings set value = p_pages_per_day::text where key = 'feed_pages_per_day';
end $$;
revoke all on function public.set_feed(boolean, int) from public, anon;
grant execute on function public.set_feed(boolean, int) to authenticated;

-- True at most once every 3 hours, and only when something is waiting.
create or replace function public.review_mail_due() returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from reports)
     and not exists (select 1 from photo_checks c join posts p on p.id = c.post_id
                     where (p.status = 'pending' and c.verdict = 'review') or c.verdict = 'illegal') then return false; end if;
  insert into app_settings as s values ('review_mail_at', now()::text)
    on conflict (key) do update set value = excluded.value where s.value::timestamptz < now() - interval '3 hours';
  return found;
end $$;
revoke all on function public.review_mail_due() from public, anon, authenticated;
grant execute on function public.review_mail_due() to service_role;
