-- CurveCrew backend, migration 0018: Premium buyers don't need a handle for
-- AI answers in "Describe your drive". The purchase, checked with Apple, is a
-- stronger limit than a handle, which is free to make. Every cap stays: 60 per
-- purchase in 30 days, then 40 per account, 80 per network and 500 for everyone
-- in 24 hours. Naming a car from a photo (free) still needs a handle.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
-- Needs 0016. No app update and no function to redeploy.

create or replace function public.reserve_road_ai(p_user uuid, p_ip_hash text, p_month_limit int default 60,
                                                  p_user_limit int default 40, p_ip_limit int default 80,
                                                  p_global_limit int default 500)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p text := public.premium_purchase(p_user); since timestamptz := now() - interval '1 day'; new_id bigint;
begin
  if p is null then return jsonb_build_object('ok', false, 'reason', 'premium'); end if;
  -- The same lock reserve_ai takes, so questions sent together can't slip past.
  perform pg_advisory_xact_lock(hashtext('ai_usage:road'));
  if (select count(*) from ai_usage where purchase = p and ok is distinct from false
      and created_at > now() - interval '30 days') >= p_month_limit then
    return jsonb_build_object('ok', false, 'reason', 'month');
  end if;
  if (select count(*) from ai_usage where kind = 'road' and user_id = p_user and created_at > since) >= p_user_limit then
    return jsonb_build_object('ok', false, 'reason', 'account');
  end if;
  if p_ip_hash is not null and
     (select count(*) from ai_usage where kind = 'road' and ip_hash = p_ip_hash and created_at > since) >= p_ip_limit then
    return jsonb_build_object('ok', false, 'reason', 'network');
  end if;
  if (select count(*) from ai_usage where kind = 'road' and created_at > since) >= p_global_limit then
    return jsonb_build_object('ok', false, 'reason', 'everyone');
  end if;
  insert into ai_usage (kind, user_id, ip_hash, purchase) values ('road', p_user, p_ip_hash, p) returning id into new_id;
  return jsonb_build_object('ok', true, 'id', new_id);
end $$;
revoke all on function public.reserve_road_ai(uuid, text, int, int, int, int) from public, anon, authenticated;
grant execute on function public.reserve_road_ai(uuid, text, int, int, int, int) to service_role;
