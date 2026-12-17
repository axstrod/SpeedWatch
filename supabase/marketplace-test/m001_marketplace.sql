-- SpeedWatch marketplace, TEST ONLY. Not part of supabase/migrations.
-- Run on the speedwatch-test project only, after 0001-0012.
--
-- The server is the source of truth for money:
--   * Prices are read from the stored listing; the app never sends an amount.
--   * Commission is worked out here from market_config (5% by default).
--   * Orders are created by market_create_order (idempotent per buyer + key).
--   * Only the payment webhook (service role) can mark an order paid or refunded.
--   * The ledger is append-only: nobody can update or delete a line.
--   * Routes are readable only by the seller and by buyers with a paid order.
--   * Rate changes go through market_set_config, which writes the audit log.

-- Config ---------------------------------------------------------------------

create table public.market_config (
  id int primary key default 1 check (id = 1),
  standard_bps int not null default 500 check (standard_bps between 0 and 3000),
  promo_bps int check (promo_bps between 0 and 3000),
  promo_ends timestamptz,
  processing_payer text not null default 'seller' check (processing_payer in ('seller', 'platform')),
  card_bps int not null default 290,
  card_fixed_cents int not null default 30,
  hold_days int not null default 7 check (hold_days between 0 and 30),
  updated_at timestamptz not null default now()
);
insert into public.market_config (id) values (1);
alter table public.market_config enable row level security;
create policy "anyone reads market config" on public.market_config for select using (true);

-- Sellers --------------------------------------------------------------------

create table public.market_sellers (
  id uuid primary key references auth.users (id) on delete cascade,
  handle text not null unique check (handle ~ '^[A-Za-z0-9_]{3,20}$'),
  bio text not null default '' check (length(bio) <= 300),
  region text not null check (length(region) between 2 and 80),
  agreed_rules_at timestamptz not null default now(),
  -- Set only by the server (Stripe Connect webhook) and admins.
  stripe_account_id text,
  payouts_enabled boolean not null default false,
  verified boolean not null default false,
  suspended boolean not null default false,
  rate_bps int check (rate_bps between 0 and 3000),
  created_at timestamptz not null default now()
);
alter table public.market_sellers enable row level security;
create policy "anyone reads sellers" on public.market_sellers for select using (true);
create policy "become a seller" on public.market_sellers for insert to authenticated with check (id = auth.uid());
create policy "edit own seller profile" on public.market_sellers for update to authenticated using (id = auth.uid());
-- Sellers may change only their own text fields.
revoke update on public.market_sellers from authenticated, anon;
grant update (handle, bio, region) on public.market_sellers to authenticated;
revoke select (stripe_account_id) on public.market_sellers from anon, authenticated;

-- Listings -------------------------------------------------------------------

create table public.market_listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.market_sellers (id) on delete cascade,
  title text not null check (length(title) between 6 and 80),
  category text not null check (category in ('mtb', 'dirt', 'offroad', 'digital', 'experience')),
  delivery text not null check (delivery in ('digital', 'booking')),
  summary text not null check (length(summary) between 40 and 4000),
  region text not null check (length(region) between 2 and 80),
  area_lat double precision,
  area_lng double precision,
  price_cents int not null check (price_cents between 100 and 50000),
  vehicles text[] not null check (cardinality(vehicles) between 1 and 6),
  difficulty int not null check (difficulty between 1 and 4),
  terrain text not null default '',
  surface text not null default '',
  distance_mi numeric(6, 1),
  duration_min int,
  elev_gain_ft int,
  elev_loss_ft int,
  season text not null default '',
  restrictions text not null default '',
  equipment text not null default '',
  hazards text not null default '',
  what_you_get text[] not null check (cardinality(what_you_get) >= 1),
  access text not null check (access in ('publicLegal', 'privateAuthorized', 'designatedArea', 'permissionRequired', 'unverified')),
  access_evidence text not null default '',
  sensitive boolean not null default false,
  last_verified date not null default current_date,
  capacity int check (capacity between 1 and 100),
  photos text[] not null default '{}',
  status text not null default 'in_review' check (status in ('in_review', 'published', 'removed')),
  views int not null default 0,
  created_at timestamptz not null default now(),
  check (delivery = 'digital' or capacity is not null),
  check (not (access = 'privateAuthorized' and length(access_evidence) < 20)),
  check (not (access = 'unverified' and delivery = 'booking'))
);
create index market_listings_live on public.market_listings (category, created_at desc) where status = 'published';
create index market_listings_seller on public.market_listings (seller_id);
create index market_listings_area on public.market_listings (area_lat, area_lng) where status = 'published';
alter table public.market_listings enable row level security;

-- New and edited listings: public pin rounded to ~1 mile, status decided here.
create or replace function public.market_listing_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from market_sellers where id = new.seller_id and not suspended) then
    raise exception 'seller missing or suspended';
  end if;
  new.area_lat := (round((new.area_lat / 0.015)::numeric) * 0.015)::double precision;
  new.area_lng := (round((new.area_lng / 0.015)::numeric) * 0.015)::double precision;
  if not public.is_admin() then
    -- Unverified places can't be called legal.
    if new.access not in ('publicLegal', 'privateAuthorized', 'designatedArea')
       and (new.title || ' ' || new.summary) ~* '\m(legal|legally|permitted|sanctioned)\M' then
      raise exception 'unverified access can''t be described as legal';
    end if;
    new.views := coalesce(old.views, 0);
    -- Private land waits for an admin; everything else goes live.
    if tg_op = 'INSERT' or new.access is distinct from old.access or new.access_evidence is distinct from old.access_evidence then
      new.status := case when new.access = 'privateAuthorized' then 'in_review' else 'published' end;
    elsif new.status = 'published' and old.status <> 'published' then
      new.status := old.status;   -- only admins re-publish a pulled listing
    end if;
  end if;
  return new;
end $$;
create trigger market_listing_guard before insert or update on public.market_listings
  for each row execute function public.market_listing_guard();

create policy "read live listings" on public.market_listings for select
  using (status = 'published' or seller_id = auth.uid() or public.is_admin());
create policy "sellers add listings" on public.market_listings for insert to authenticated
  with check (seller_id = auth.uid());
create policy "sellers edit own listings" on public.market_listings for update to authenticated
  using (seller_id = auth.uid() or public.is_admin()) with check (seller_id = auth.uid() or public.is_admin());
revoke select (access_evidence) on public.market_listings from anon;

-- Full routes: seller and paying buyers only. Sensitive routes: seller only.
create table public.market_listing_routes (
  listing_id uuid primary key references public.market_listings (id) on delete cascade,
  points jsonb not null check (jsonb_typeof(points) = 'array' and jsonb_array_length(points) between 2 and 20000)
);
alter table public.market_listing_routes enable row level security;
create policy "seller writes route" on public.market_listing_routes for all to authenticated
  using (exists (select 1 from market_listings l where l.id = listing_id and l.seller_id = auth.uid()))
  with check (exists (select 1 from market_listings l where l.id = listing_id and l.seller_id = auth.uid()));

-- Orders and ledger ----------------------------------------------------------

create table public.market_orders (
  id uuid primary key default gen_random_uuid(),
  idempotency_key text not null check (length(idempotency_key) between 8 and 80),
  listing_id uuid not null references public.market_listings (id),
  buyer_id uuid not null references auth.users (id) on delete cascade,
  seller_id uuid not null references public.market_sellers (id),
  price_cents int not null check (price_cents > 0),
  rate_bps int not null,
  commission_cents int not null,
  processing_cents int not null,
  processing_payer text not null,
  seller_net_cents int not null,
  platform_net_cents int not null,
  status text not null default 'pending' check (status in ('pending', 'paid', 'refunded')),
  payout_state text not null default 'held' check (payout_state in ('held', 'available', 'paid_out', 'cancelled')),
  booking_date date,
  stripe_payment_intent text unique,
  created_at timestamptz not null default now(),
  paid_at timestamptz,
  refunded_at timestamptz,
  available_at timestamptz,
  unique (buyer_id, idempotency_key),
  check (seller_net_cents + commission_cents + (case when processing_payer = 'seller' then processing_cents else 0 end) = price_cents)
);
create index market_orders_buyer on public.market_orders (buyer_id, created_at desc);
create index market_orders_seller on public.market_orders (seller_id, created_at desc);
alter table public.market_orders enable row level security;
create policy "buyers and sellers read their orders" on public.market_orders for select to authenticated
  using (buyer_id = auth.uid() or seller_id = auth.uid() or public.is_admin());
-- No insert/update/delete policies: only the functions below write orders.

create policy "buyers read route" on public.market_listing_routes for select to authenticated
  using (exists (
    select 1 from market_listings l join market_orders o on o.listing_id = l.id
    where l.id = listing_id and not l.sensitive and o.buyer_id = auth.uid() and o.status = 'paid'));

create table public.market_ledger (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  order_id uuid references public.market_orders (id),
  seller_id uuid,
  kind text not null check (kind in ('sale', 'commission', 'processing_fee', 'refund', 'commission_reversal', 'payout')),
  account text not null check (account in ('seller_balance', 'platform_commission', 'processor', 'buyer')),
  cents int not null,
  note text not null default ''
);
create index market_ledger_order on public.market_ledger (order_id);
alter table public.market_ledger enable row level security;
create policy "admins read ledger" on public.market_ledger for select to authenticated using (public.is_admin());
create policy "sellers read own ledger" on public.market_ledger for select to authenticated
  using (seller_id = auth.uid() and account = 'seller_balance');
revoke update, delete, truncate on public.market_ledger from anon, authenticated, service_role;

create table public.market_admin_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor uuid,
  action text not null,
  detail text not null
);
alter table public.market_admin_log enable row level security;
create policy "admins read log" on public.market_admin_log for select to authenticated using (public.is_admin());
revoke update, delete, truncate on public.market_admin_log from anon, authenticated, service_role;

create table public.market_reports (
  id uuid primary key default gen_random_uuid(),
  at timestamptz not null default now(),
  listing_id uuid not null references public.market_listings (id) on delete cascade,
  reporter uuid not null default auth.uid() references auth.users (id) on delete cascade,
  reason text not null check (length(reason) between 3 and 60),
  note text not null default '' check (length(note) <= 500),
  open boolean not null default true,
  unique (listing_id, reporter)
);
alter table public.market_reports enable row level security;
create policy "report a listing" on public.market_reports for insert to authenticated with check (reporter = auth.uid());
create policy "admins read reports" on public.market_reports for select to authenticated using (public.is_admin());

-- Three reports from different people pull a listing for review.
create or replace function public.market_report_pull() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from market_reports where listing_id = new.listing_id and open) >= 3 then
    update market_listings set status = 'in_review' where id = new.listing_id and status = 'published';
  end if;
  return new;
end $$;
create trigger market_report_pull after insert on public.market_reports
  for each row execute function public.market_report_pull();

-- Money functions ------------------------------------------------------------

create or replace function public.market_rate(p_seller uuid) returns int
language sql stable security definer set search_path = public as $$
  select coalesce(
    (select rate_bps from market_sellers where id = p_seller),
    (select promo_bps from market_config where id = 1 and promo_bps is not null and (promo_ends is null or promo_ends > now())),
    (select standard_bps from market_config where id = 1));
$$;

-- What a sale would cost, from the stored price. Same math as Commission.swift.
create or replace function public.market_quote(p_listing uuid)
returns table (price_cents int, rate_bps int, commission_cents int, processing_cents int,
               processing_payer text, seller_net_cents int, platform_net_cents int)
language plpgsql stable security definer set search_path = public as $$
declare l market_listings; c market_config; r int; comm int; fee int;
begin
  select * into l from market_listings where id = p_listing;
  if l.id is null then raise exception 'listing not found'; end if;
  select * into c from market_config where id = 1;
  r := least(greatest(market_rate(l.seller_id), 0), 3000);
  comm := (l.price_cents * r + 5000) / 10000;
  fee := (l.price_cents * c.card_bps + 5000) / 10000 + c.card_fixed_cents;
  return query select l.price_cents, r, comm, fee, c.processing_payer,
    case when c.processing_payer = 'seller' then l.price_cents - comm - fee else l.price_cents - comm end,
    case when c.processing_payer = 'seller' then comm else comm - fee end;
end $$;

-- Creates (or returns) a pending order. Payment is taken by the checkout
-- Edge Function, and the Stripe webhook calls market_mark_paid.
create or replace function public.market_create_order(p_listing uuid, p_key text, p_booking_date date default null)
returns public.market_orders
language plpgsql security definer set search_path = public as $$
declare l market_listings; s market_sellers; q record; o market_orders; taken int;
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  select * into o from market_orders where buyer_id = auth.uid() and idempotency_key = p_key;
  if o.id is not null then return o; end if;
  select * into l from market_listings where id = p_listing for share;
  if l.id is null or l.status <> 'published' then raise exception 'not for sale'; end if;
  if l.seller_id = auth.uid() then raise exception 'can''t buy your own listing'; end if;
  select * into s from market_sellers where id = l.seller_id;
  if s.suspended or not s.payouts_enabled then raise exception 'seller can''t take payments'; end if;
  if l.delivery = 'digital' and exists (select 1 from market_orders where listing_id = l.id and buyer_id = auth.uid() and status = 'paid') then
    raise exception 'already owned';
  end if;
  if l.delivery = 'booking' then
    if p_booking_date is null or p_booking_date < current_date then raise exception 'pick a ride day'; end if;
    select count(*) into taken from market_orders where listing_id = l.id and booking_date = p_booking_date and status in ('pending', 'paid');
    if taken >= l.capacity then raise exception 'fully booked'; end if;
  end if;
  if (select count(*) from market_orders where buyer_id = auth.uid() and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'too many orders, try later';
  end if;
  select * into q from market_quote(l.id);
  insert into market_orders (idempotency_key, listing_id, buyer_id, seller_id, price_cents, rate_bps, commission_cents,
                             processing_cents, processing_payer, seller_net_cents, platform_net_cents, booking_date)
  values (p_key, l.id, auth.uid(), l.seller_id, q.price_cents, q.rate_bps, q.commission_cents,
          q.processing_cents, q.processing_payer, q.seller_net_cents, q.platform_net_cents,
          case when l.delivery = 'booking' then p_booking_date end)
  returning * into o;
  return o;
end $$;
revoke execute on function public.market_create_order(uuid, text, date) from public, anon;
grant execute on function public.market_create_order(uuid, text, date) to authenticated;

-- Webhook only (service role): payment succeeded. Writes the ledger once.
create or replace function public.market_mark_paid(p_order uuid, p_payment_intent text)
returns void language plpgsql security definer set search_path = public as $$
declare o market_orders; hold int;
begin
  select * into o from market_orders where id = p_order for update;
  if o.id is null then raise exception 'order not found'; end if;
  if o.status = 'paid' then return; end if;            -- webhook retries are harmless
  if o.status <> 'pending' then raise exception 'order is %', o.status; end if;
  select hold_days into hold from market_config where id = 1;
  update market_orders set status = 'paid', paid_at = now(), stripe_payment_intent = p_payment_intent,
    available_at = now() + make_interval(days => hold) where id = o.id;
  insert into market_ledger (order_id, seller_id, kind, account, cents, note) values
    (o.id, o.seller_id, 'sale', 'buyer', -o.price_cents, ''),
    (o.id, o.seller_id, 'sale', 'seller_balance', o.seller_net_cents, ''),
    (o.id, o.seller_id, 'commission', 'platform_commission', o.commission_cents, o.rate_bps || ' bps'),
    (o.id, o.seller_id, 'processing_fee', 'processor', o.processing_cents, 'paid by ' || o.processing_payer);
  if o.processing_payer = 'platform' then
    insert into market_ledger (order_id, seller_id, kind, account, cents, note)
    values (o.id, o.seller_id, 'processing_fee', 'platform_commission', -o.processing_cents, 'card fee from commission');
  end if;
end $$;

-- Webhook or admin: full refund. Commission goes back; the card fee is lost.
create or replace function public.market_refund(p_order uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare o market_orders; back int;
begin
  if auth.role() <> 'service_role' and not public.is_admin() then raise exception 'admins only'; end if;
  select * into o from market_orders where id = p_order for update;
  if o.status <> 'paid' then raise exception 'only paid orders can be refunded'; end if;
  back := case when o.processing_payer = 'seller' then o.seller_net_cents + o.processing_cents else o.seller_net_cents end;
  update market_orders set status = 'refunded', refunded_at = now(),
    payout_state = case when payout_state = 'paid_out' then 'paid_out' else 'cancelled' end where id = o.id;
  insert into market_ledger (order_id, seller_id, kind, account, cents, note) values
    (o.id, o.seller_id, 'refund', 'buyer', o.price_cents, p_reason),
    (o.id, o.seller_id, 'refund', 'seller_balance', -back, p_reason),
    (o.id, o.seller_id, 'commission_reversal', 'platform_commission', -o.commission_cents, 'commission returned');
  insert into market_admin_log (actor, action, detail) values (auth.uid(), 'refund', o.id || ': ' || p_reason);
end $$;

-- Functions are executable by PUBLIC by default; the webhook one must not be.
revoke execute on function public.market_mark_paid(uuid, text) from public, anon, authenticated;
grant execute on function public.market_mark_paid(uuid, text) to service_role;

-- Admin: change rates. Every change is logged with a reason.
create or replace function public.market_set_config(p_standard int, p_promo int, p_promo_ends timestamptz,
                                                    p_payer text, p_hold int, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare c market_config;
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  if length(coalesce(p_reason, '')) < 4 then raise exception 'give a reason'; end if;
  select * into c from market_config where id = 1;
  update market_config set standard_bps = p_standard, promo_bps = p_promo, promo_ends = p_promo_ends,
    processing_payer = p_payer, hold_days = p_hold, updated_at = now() where id = 1;
  insert into market_admin_log (actor, action, detail) values (auth.uid(), 'commission settings',
    format('standard %s->%s bps, promo %s->%s, payer %s->%s, hold %s->%s. Reason: %s',
           c.standard_bps, p_standard, c.promo_bps, p_promo, c.processing_payer, p_payer, c.hold_days, p_hold, p_reason));
end $$;

-- Admin totals. Only paid orders are revenue.
create or replace function public.market_admin_totals(p_from timestamptz default '-infinity', p_to timestamptz default 'infinity')
returns table (gmv bigint, commission bigint, processing bigint, platform_net bigint, refunds bigint,
               completed bigint, held bigint, available bigint, paid_out bigint)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  return query select
    coalesce(sum(price_cents) filter (where status = 'paid'), 0),
    coalesce(sum(commission_cents) filter (where status = 'paid'), 0),
    coalesce(sum(processing_cents) filter (where status = 'paid'), 0),
    coalesce(sum(platform_net_cents) filter (where status = 'paid'), 0)
      - coalesce(sum(processing_cents) filter (where status = 'refunded' and processing_payer = 'platform'), 0),
    coalesce(sum(price_cents) filter (where status = 'refunded'), 0),
    count(*) filter (where status = 'paid'),
    coalesce(sum(seller_net_cents) filter (where status = 'paid' and payout_state = 'held'), 0),
    coalesce(sum(seller_net_cents) filter (where status = 'paid' and payout_state = 'available'), 0),
    coalesce(sum(seller_net_cents) filter (where payout_state = 'paid_out'), 0)
  from market_orders where coalesce(paid_at, created_at) between p_from and p_to;
end $$;

-- Admin moderation.
create or replace function public.market_moderate(p_listing uuid, p_status text, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'admins only'; end if;
  if p_status not in ('published', 'removed', 'in_review') then raise exception 'bad status'; end if;
  update market_listings set status = p_status where id = p_listing;
  update market_reports set open = false where listing_id = p_listing;
  insert into market_admin_log (actor, action, detail) values (auth.uid(), 'listing ' || p_status, p_listing || ': ' || p_reason);
end $$;
