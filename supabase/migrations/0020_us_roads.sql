-- CurveCrew backend, migration 0020: the nationwide road list, kept private.
-- The road files sit in a private Storage bucket, one per 1 degree square.
-- A signed-in app (anonymous sign-in counts) asks road_squares() for the
-- squares around the driver. The function counts what each account and each
-- network has taken, and only squares it granted can be downloaded.
-- Limits slow down copying. They can't make it impossible.
-- Safe to run twice. Deletes nothing people made.

insert into storage.buckets (id, name, public, file_size_limit)
values ('usroads', 'usroads', false, 5242880)
on conflict (id) do update set public = false;

-- What exists: filled by set_road_squares() below.
create table if not exists public.road_square_files (
  name text primary key check (name ~ '^-?[0-9]{1,2}_-?[0-9]{1,3}$'),
  hash text not null,
  roads int not null,
  updated_at timestamptz not null default now()
);
alter table public.road_square_files enable row level security;
-- No policies: nobody can list the squares.

-- Who was given what.
create table if not exists public.road_square_grants (
  user_id uuid not null references auth.users (id) on delete cascade,
  name text not null,
  ip_hash text,
  created_at timestamptz not null default now(),
  primary key (user_id, name)
);
create index if not exists road_square_grants_ip on public.road_square_grants (ip_hash, created_at desc);
alter table public.road_square_grants enable row level security;
-- No policies: only the functions below read or write it.

-- Asks for up to 30 squares. Returns {"squares": {"34_-118": {"hash": "...", "roads": 120}},
-- "limited": false}. A square with no roads is left out. Per account: 60 new
-- squares a day and 200 in 30 days (one place needs about 15). Per network: 400 a day.
create or replace function public.road_squares(p_names text[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  ip text := public.client_ip_hash();
  ask text[];
  fresh text[];
  room int;
begin
  if me is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if coalesce(array_length(p_names, 1), 0) > 30 then raise exception 'too many squares'; end if;
  perform pg_advisory_xact_lock(hashtext('road_squares:' || me::text));
  if ip is not null then perform pg_advisory_xact_lock(hashtext('road_squares_ip:' || ip)); end if;

  select coalesce(array_agg(f.name order by u.at), '{}') into ask
    from (select n, min(o) as at from unnest(p_names) with ordinality as x(n, o) group by n) u
    join road_square_files f on f.name = u.n;
  -- Squares taken in the last 30 days can be fetched again without counting twice.
  select coalesce(array_agg(n order by o), '{}') into fresh
    from unnest(ask) with ordinality as x(n, o)
    where not exists (select 1 from road_square_grants g
                      where g.user_id = me and g.name = x.n and g.created_at > now() - interval '30 days');
  select least(
    60 - count(*) filter (where created_at > now() - interval '1 day'),
    200 - count(*) filter (where created_at > now() - interval '30 days')) into room
    from road_square_grants where user_id = me;
  if ip is not null then
    select least(room, 400 - count(*)) into room
      from road_square_grants where ip_hash = ip and created_at > now() - interval '1 day';
  end if;
  room := greatest(room, 0);
  insert into road_square_grants (user_id, name, ip_hash)
    select me, n, ip from unnest(fresh[1:room]) as x(n)
    on conflict (user_id, name) do update set created_at = now(), ip_hash = excluded.ip_hash;

  return jsonb_build_object(
    'squares', coalesce((select jsonb_object_agg(f.name, jsonb_build_object('hash', f.hash, 'roads', f.roads))
                         from road_square_files f join road_square_grants g on g.name = f.name and g.user_id = me
                         where f.name = any(ask) and g.created_at > now() - interval '30 days'), '{}'::jsonb),
    'limited', coalesce(array_length(fresh, 1), 0) > room);
end $$;
revoke all on function public.road_squares(text[]) from public, anon;
grant execute on function public.road_squares(text[]) to authenticated;

-- Storage asks this before each download.
create or replace function public.has_road_square(p_object text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from road_square_grants
                 where user_id = auth.uid() and name || '.json' = p_object and created_at > now() - interval '30 days')
$$;
revoke all on function public.has_road_square(text) from public, anon;
grant execute on function public.has_road_square(text) to authenticated;

drop policy if exists "usroads: only squares you were given" on storage.objects;
create policy "usroads: only squares you were given" on storage.objects for select to authenticated
  using (bucket_id = 'usroads' and public.has_road_square(name));

-- ---------------------------------------------------------------- putting files in
-- One account may replace the road files. Its sign-in is kept in the project's
-- private files, so nobody handles the database's secret key. Remove its row to
-- lock the files.
create table if not exists public.road_uploaders (user_id uuid primary key references auth.users (id) on delete cascade);
alter table public.road_uploaders enable row level security;
insert into public.road_uploaders select id from auth.users where id = '910570b0-da29-4a2b-b64c-b88b5a405d43' on conflict do nothing;

create or replace function public.is_road_uploader() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from road_uploaders where user_id = auth.uid())
$$;
revoke all on function public.is_road_uploader() from public, anon;
grant execute on function public.is_road_uploader() to authenticated;

drop policy if exists "usroads: uploader reads" on storage.objects;
create policy "usroads: uploader reads" on storage.objects for select to authenticated
  using (bucket_id = 'usroads' and public.is_road_uploader());
drop policy if exists "usroads: uploader adds" on storage.objects;
create policy "usroads: uploader adds" on storage.objects for insert to authenticated
  with check (bucket_id = 'usroads' and public.is_road_uploader());
drop policy if exists "usroads: uploader replaces" on storage.objects;
create policy "usroads: uploader replaces" on storage.objects for update to authenticated
  using (bucket_id = 'usroads' and public.is_road_uploader())
  with check (bucket_id = 'usroads' and public.is_road_uploader());

-- Says which squares exist, once their files are in: {"34_-118": [120, "hash"]}.
create or replace function public.set_road_squares(p_tiles jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.is_road_uploader() then raise exception 'not allowed' using errcode = '42501'; end if;
  insert into road_square_files (name, roads, hash)
    select key, (value ->> 0)::int, value ->> 1 from jsonb_each(p_tiles)
    on conflict (name) do update set roads = excluded.roads, hash = excluded.hash, updated_at = now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.set_road_squares(jsonb) from public, anon;
grant execute on function public.set_road_squares(jsonb) to authenticated;
