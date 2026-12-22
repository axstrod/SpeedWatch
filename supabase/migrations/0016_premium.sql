-- CurveCrew 0016: Premium subscriptions, checked by the server.
-- Paste into Supabase > SQL Editor > New query, press Run. Run after 0012.
-- Safe to run twice.
--
--   * public.subscriptions (from 0001) becomes one row per Apple purchase, so
--     one person can hold a subscription and the lifetime purchase. Only the
--     "premium" Edge Function writes it, after checking Apple's signature.
--   * A purchase counts for one account at a time: the last one that proved it.
--   * reserve_road_ai(): "Describe your drive" costs money per question, so the
--     server refuses accounts without Premium, and gives each purchase 60 AI
--     answers per rolling 30 days on top of the daily caps from 0011.

-- ---------------------------------------------------------------- purchases
do $$
begin
  if exists (select 1 from pg_constraint where conname = 'subscriptions_pkey'
             and conrelid = 'public.subscriptions'::regclass
             and pg_get_constraintdef(oid) = 'PRIMARY KEY (user_id)') then
    alter table public.subscriptions drop constraint subscriptions_pkey;
    alter table public.subscriptions add primary key (original_transaction_id);
  end if;
end $$;
create index if not exists subscriptions_user on public.subscriptions (user_id);
alter table public.subscriptions add column if not exists environment text not null default 'Production';
-- When Apple signed what we stored: older news never overwrites newer news.
alter table public.subscriptions add column if not exists signed_at timestamptz not null default 'epoch';

-- p_user null = a notification from Apple: updates a purchase we know, never
-- creates one (we don't know whose it is until the app shows it to us).
create or replace function public.apply_purchase(p_original_id text, p_user uuid, p_product text, p_expires timestamptz,
                                                 p_status text, p_environment text, p_signed_at timestamptz)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if p_user is not null then
    insert into subscriptions (original_transaction_id, user_id, product_id, expires_at, status, environment, signed_at)
    values (p_original_id, p_user, p_product, p_expires, p_status, p_environment, p_signed_at)
    on conflict (original_transaction_id) do update set user_id = excluded.user_id;
  end if;
  update subscriptions set product_id = p_product, expires_at = p_expires, status = p_status,
         environment = p_environment, signed_at = p_signed_at, updated_at = now()
  where original_transaction_id = p_original_id and signed_at <= p_signed_at
    -- The app only knows the paid-up date; don't let it cut Apple's grace period short.
    and not (status = 'grace' and p_status = 'active' and p_expires < expires_at);
  return found;
end $$;
revoke all on function public.apply_purchase(text, uuid, text, timestamptz, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.apply_purchase(text, uuid, text, timestamptz, text, text, timestamptz) to service_role;

-- The purchase that gives this account Premium right now, or null. No end date
-- = lifetime.
create or replace function public.premium_purchase(p_user uuid) returns text
language sql stable security definer set search_path = public as $$
  select original_transaction_id from subscriptions
  where user_id = p_user and status in ('active', 'grace') and (expires_at is null or expires_at > now())
  order by expires_at desc nulls first limit 1
$$;
revoke all on function public.premium_purchase(uuid) from public, anon, authenticated;
grant execute on function public.premium_purchase(uuid) to service_role;

-- ---------------------------------------------------------------- AI questions
-- Counted per purchase, not per account, so moving a purchase between accounts
-- doesn't refill the month. Failed calls don't use up the month (the daily
-- caps still count them).
alter table public.ai_usage add column if not exists purchase text;
create index if not exists ai_usage_purchase on public.ai_usage (purchase, created_at desc) where purchase is not null;

-- Same answer shape as reserve_ai, plus the reasons "premium" and "month".
create or replace function public.reserve_road_ai(p_user uuid, p_ip_hash text, p_month_limit int default 60,
                                                  p_user_limit int default 40, p_ip_limit int default 80,
                                                  p_global_limit int default 500)
returns jsonb language plpgsql security definer set search_path = public as $$
declare p text := public.premium_purchase(p_user); slot jsonb;
begin
  if p is null then return jsonb_build_object('ok', false, 'reason', 'premium'); end if;
  -- The same lock reserve_ai takes, so questions sent together can't slip past.
  perform pg_advisory_xact_lock(hashtext('ai_usage:road'));
  if (select count(*) from ai_usage where purchase = p and ok is distinct from false
      and created_at > now() - interval '30 days') >= p_month_limit then
    return jsonb_build_object('ok', false, 'reason', 'month');
  end if;
  slot := public.reserve_ai('road', p_user, p_ip_hash, p_user_limit, p_ip_limit, p_global_limit);
  if (slot ->> 'ok')::boolean then
    update ai_usage set purchase = p where id = (slot ->> 'id')::bigint;
  end if;
  return slot;
end $$;
revoke all on function public.reserve_road_ai(uuid, text, int, int, int, int) from public, anon, authenticated;
grant execute on function public.reserve_road_ai(uuid, text, int, int, int, int) to service_role;
