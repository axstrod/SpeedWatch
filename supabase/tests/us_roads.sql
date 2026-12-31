-- Checks migrations 0020 and 0022 on a scratch database (see the setup in the lines below).
-- psql -v ON_ERROR_STOP=1 -f supabase/tests/us_roads.sql
create schema auth; create schema storage;
create role anon; create role authenticated;
create table auth.users (id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('test.uid', true), '')::uuid $$;
create function public.client_ip_hash() returns text language sql stable as $$ select nullif(current_setting('test.ip', true), '') $$;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint);
create table storage.objects (bucket_id text, name text);
insert into auth.users values ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
\ir ../migrations/0020_us_roads.sql
\ir ../migrations/0022_road_squares_30_days.sql
\ir ../migrations/0022_road_squares_30_days.sql
insert into road_square_files (name, hash, roads) select '30_-' || i, 'h' || i, 1 from generate_series(1, 90) i;
insert into road_square_grants (user_id, name, created_at) values
  ('00000000-0000-0000-0000-00000000000b', '30_-1', now() - interval '31 days'),
  ('00000000-0000-0000-0000-00000000000b', '30_-2', now() - interval '29 days'),
  ('00000000-0000-0000-0000-00000000000a', '30_-3', now() - interval '40 days');
set test.uid = '00000000-0000-0000-0000-00000000000a';
do $$
declare j jsonb;
begin
  j := road_squares(array['30_-3', '30_-4', '99_-1']);
  assert j -> 'squares' ? '30_-3' and j -> 'squares' ? '30_-4', 'an expired square can be asked for again';
  assert not (j -> 'squares' ? '99_-1') and not (j ->> 'limited')::boolean, 'a square with no roads is left out';
  assert not exists (select 1 from road_square_grants where created_at < now() - interval '30 days'), 'old rows are gone, everyone''s';
  assert exists (select 1 from road_square_grants where name = '30_-2'), 'newer rows stay';
  assert has_road_square('30_-3.json') and not has_road_square('30_-2.json'), 'only your own squares';
  for k in 0..2 loop
    j := road_squares((select array_agg('30_-' || i) from generate_series(5 + k * 28, 32 + k * 28) i));
  end loop;
  assert (j ->> 'limited')::boolean, 'the daily limit still works';
  assert (select count(*) from road_square_grants where user_id = auth.uid()) = 60, 'sixty a day';
end $$;
select 'ok' as us_roads;
