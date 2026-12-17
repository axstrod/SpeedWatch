-- SpeedWatch 0009: road finder usage log (per-account daily limit for the
-- road-finder Edge Function). Only the service role writes or reads it.
create table if not exists public.road_ai_log (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists road_ai_log_user_time on public.road_ai_log (user_id, created_at);
alter table public.road_ai_log enable row level security;
-- No policies: clients can't touch it; the function uses the service role.
