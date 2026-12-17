-- SpeedWatch backend, migration 0011: limits that hold up under abuse.
-- Written after the 2026-12-17 stress test. It found:
--   * 60 AI car lookups sent at once from one account all got past the
--     40-a-day cap (the function counted, called Claude, and only then logged);
--   * anonymous accounts are free and unlimited, so a per-account cap alone
--     doesn't cap the Anthropic bill;
--   * shows, spots, posts, comments, events and rides had no posting limit
--     (one account posted 1,400 car shows in a minute);
--   * builds could be inserted directly, skipping share_build's 20-build cap;
--   * a double-tapped "Share build" failed with a duplicate-key error;
--   * the builds feed downloaded every full build sheet and every like.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once,
-- after the car-culture migration (the one that creates builds and car_spots).
-- Safe to run twice.

-- ---------------------------------------------------------------- who is asking
-- A hash of the caller's IP, from the headers PostgREST passes in. Used only
-- to count; the IP itself is never stored. Null when there are no headers
-- (SQL editor, service role jobs), and then IP limits are skipped.
create or replace function public.client_ip_hash() returns text
language sql stable set search_path = public as $$
  select md5('speedwatch:' || nullif(trim(coalesce(
           h ->> 'cf-connecting-ip',
           split_part(h ->> 'x-forwarded-for', ',', 1),
           h ->> 'x-real-ip')), ''))
  from (select nullif(current_setting('request.headers', true), '')::json as h) s
$$;

-- ---------------------------------------------------------------- new accounts
-- Anonymous sign-in itself is limited in the dashboard (Authentication > Rate
-- Limits). On top of that, an account can't post, comment or use the AI until
-- it picks a handle, so cap new handles per network: 20 a day. Phones on the
-- same mobile carrier can share an IP, which is why this isn't lower.
create table if not exists public.handle_signups (
  ip_hash text not null,
  created_at timestamptz not null default now()
);
create index if not exists handle_signups_ip on public.handle_signups (ip_hash, created_at desc);
alter table public.handle_signups enable row level security;
-- No policies: only the trigger below writes it.

create or replace function public.profiles_signup_limit() returns trigger
language plpgsql security definer set search_path = public as $$
declare ip text := public.client_ip_hash();
begin
  if ip is null then return new; end if;
  perform pg_advisory_xact_lock(hashtext('handle_signups:' || ip));
  if (select count(*) from handle_signups where ip_hash = ip and created_at > now() - interval '1 day') >= 20 then
    raise exception 'too many new accounts from this network today, try again tomorrow';
  end if;
  insert into handle_signups (ip_hash) values (ip);
  delete from handle_signups where created_at < now() - interval '2 days';
  return new;
end $$;
drop trigger if exists profiles_signup_limit on public.profiles;
create trigger profiles_signup_limit before insert on public.profiles
  for each row execute function public.profiles_signup_limit();

-- ---------------------------------------------------------------- AI calls
-- One log for every AI Edge Function (spot-car now; road-finder can move here).
-- reserve_ai() counts and logs in one locked step BEFORE the function calls
-- Claude, so requests that arrive together can't all slip under the cap.
-- Failed calls still count, so hammering a broken photo can't be free.
create table if not exists public.ai_usage (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('spot', 'road')),
  user_id uuid not null references auth.users (id) on delete cascade,
  ip_hash text,
  ok boolean,                       -- null while the call is running
  created_at timestamptz not null default now()
);
create index if not exists ai_usage_user on public.ai_usage (kind, user_id, created_at desc);
create index if not exists ai_usage_ip on public.ai_usage (kind, ip_hash, created_at desc);
create index if not exists ai_usage_time on public.ai_usage (kind, created_at desc);
alter table public.ai_usage enable row level security;
-- No policies: only Edge Functions (service role) read or write it.

-- Returns {"ok": true, "id": n} or {"ok": false, "reason": "account"|"network"|"everyone"|"handle"}.
-- Limits are per rolling 24 hours. Defaults: 40 per account, 80 per network,
-- 500 for everyone together (the real cap on the Anthropic bill).
create or replace function public.reserve_ai(p_kind text, p_user uuid, p_ip_hash text,
                                             p_user_limit int default 40, p_ip_limit int default 80,
                                             p_global_limit int default 500)
returns jsonb language plpgsql security definer set search_path = public as $$
declare since timestamptz := now() - interval '1 day'; new_id bigint;
begin
  -- One lock per kind: reservations take a millisecond, so this never queues long.
  perform pg_advisory_xact_lock(hashtext('ai_usage:' || p_kind));
  if not exists (select 1 from profiles where id = p_user) then
    return jsonb_build_object('ok', false, 'reason', 'handle');
  end if;
  if (select count(*) from ai_usage where kind = p_kind and user_id = p_user and created_at > since) >= p_user_limit then
    return jsonb_build_object('ok', false, 'reason', 'account');
  end if;
  if p_ip_hash is not null and
     (select count(*) from ai_usage where kind = p_kind and ip_hash = p_ip_hash and created_at > since) >= p_ip_limit then
    return jsonb_build_object('ok', false, 'reason', 'network');
  end if;
  if (select count(*) from ai_usage where kind = p_kind and created_at > since) >= p_global_limit then
    return jsonb_build_object('ok', false, 'reason', 'everyone');
  end if;
  insert into ai_usage (kind, user_id, ip_hash) values (p_kind, p_user, p_ip_hash) returning id into new_id;
  return jsonb_build_object('ok', true, 'id', new_id);
end $$;
revoke all on function public.reserve_ai(text, uuid, text, int, int, int) from public, anon, authenticated;
grant execute on function public.reserve_ai(text, uuid, text, int, int, int) to service_role;

-- ---------------------------------------------------------------- posting limits
-- One trigger function for every table people post to. Arguments: the column
-- holding the poster, how many, and over what window.
create or replace function public.posting_limit() returns trigger
language plpgsql security definer set search_path = public as $$
declare who uuid := (to_jsonb(new) ->> tg_argv[0])::uuid; n int;
begin
  if who is null or public.is_admin() then return new; end if;
  perform pg_advisory_xact_lock(hashtext(tg_table_name || ':' || who::text));
  execute format('select count(*) from %I.%I where %I = $1 and created_at > now() - $2::interval',
                 tg_table_schema, tg_table_name, tg_argv[0])
    into n using who, tg_argv[2];
  if n >= tg_argv[1]::int then
    raise exception 'slow down: you can post % of these every %', tg_argv[1], tg_argv[2];
  end if;
  return new;
end $$;

do $$
declare r record;
begin
  for r in select * from (values
      ('car_shows',   'author',   '5',  '1 day'),
      ('car_spots',   'author',   '30', '1 day'),
      ('builds',      'author',   '10', '1 hour'),
      ('posts',       'author',   '20', '1 day'),
      ('comments',    'author',   '60', '1 hour'),
      ('meet_events', 'author',   '5',  '1 day'),
      ('bike_rides',  'author',   '20', '1 day'),
      ('reports',     'reporter', '30', '1 day'),
      ('build_likes', 'user_id',  '200','1 hour'),
      ('reactions',   'user_id',  '200','1 hour')
    ) as t(tbl, col, lim, win)
  loop
    if to_regclass('public.' || r.tbl) is null then continue; end if;
    execute format('create index if not exists %I on public.%I (%I, created_at desc)', r.tbl || '_poster_time', r.tbl, r.col);
    execute format('drop trigger if exists %I on public.%I', r.tbl || '_posting_limit', r.tbl);
    execute format('create trigger %I before insert on public.%I for each row execute function public.posting_limit(%L, %L, %L)',
                   r.tbl || '_posting_limit', r.tbl, r.col, r.lim, r.win);
  end loop;
end $$;

-- ---------------------------------------------------------------- builds
-- Builds go in only through share_build (which holds the 20-build cap).
drop policy if exists "share a build" on public.builds;
revoke insert on public.builds from authenticated;

-- Re-sharing replaces the copy in place, so a double tap can't collide.
-- Likes are kept when you re-share; moderation starts again.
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
  perform pg_advisory_xact_lock(hashtext('builds:' || auth.uid()::text));
  if (select count(*) from builds where author = auth.uid()) >= 20
     and not exists (select 1 from builds where author = auth.uid() and local_id = p_local_id) then
    raise exception 'you have 20 shared builds already';
  end if;
  insert into builds (author, local_id, title, make, model, year, scene, whp, sheet, photo_key)
  values (auth.uid(), p_local_id, p_title, p_make, p_model, p_year, p_scene, p_whp, p_sheet, p_photo_key)
  on conflict (author, local_id) do update set
    title = excluded.title, make = excluded.make, model = excluded.model, year = excluded.year,
    scene = excluded.scene, whp = excluded.whp, sheet = excluded.sheet, photo_key = excluded.photo_key,
    status = 'pending', updated_at = now()
  returning id into new_id;
  -- Same approval rule as a new post (auto-approved on the test project).
  if (select value from app_settings where key = 'auto_approve') = 'true' then
    update builds set status = 'visible' where id = new_id;
  end if;
  return new_id;
end $$;
revoke all on function public.share_build(uuid, text, text, text, int, text, int, jsonb, text) from public, anon;
grant execute on function public.share_build(uuid, text, text, text, int, text, int, jsonb, text) to authenticated;

-- The feed: everything the list shows, without the full sheets. The app loads
-- one sheet when you open a build. Same visibility rule as the table.
create or replace function public.build_feed(p_limit int default 60)
returns table (id uuid, author uuid, title text, whp int, scene text, photo_key text, status public.mod_status,
               updated_at timestamptz, handle text, car text, mod_count int, platform text,
               like_count bigint, liked boolean)
language sql stable security definer set search_path = public as $$
  select b.id, b.author, b.title, b.whp, b.scene, b.photo_key, b.status, b.updated_at, p.handle, p.car,
         coalesce(jsonb_array_length(case when jsonb_typeof(b.sheet -> 'mods') = 'array' then b.sheet -> 'mods' end), 0),
         nullif(b.sheet #>> '{tune,platform}', ''),
         (select count(*) from build_likes l where l.build_id = b.id),
         exists (select 1 from build_likes l where l.build_id = b.id and l.user_id = auth.uid())
  from builds b join profiles p on p.id = b.author
  where auth.uid() is not null
    and ((b.status = 'visible' and not public.is_blocked(b.author)) or b.author = auth.uid() or public.is_admin())
  order by b.updated_at desc
  limit least(greatest(coalesce(p_limit, 60), 1), 100)
$$;
revoke all on function public.build_feed(int) from public, anon;
grant execute on function public.build_feed(int) to authenticated;
