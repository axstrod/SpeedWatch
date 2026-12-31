-- CurveCrew backend, migration 0022: forget which map squares an account asked
-- for after 30 days. Same road_squares() as 0020, plus the clean-up. Safe to run
-- twice. Removes only road_square_grants rows older than 30 days, as people load roads.

create index if not exists road_square_grants_age on public.road_square_grants (created_at);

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
  -- Older rows do nothing: the limits and downloads only look at the last 30 days.
  delete from road_square_grants where (user_id, name) in (
    select user_id, name from road_square_grants where created_at < now() - interval '30 days'
    order by created_at limit 500 for update skip locked);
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

