-- SpeedWatch backend, migration 0001: accounts, community photos, reports,
-- blocks, subscriptions. Paste the whole file into Supabase > SQL Editor >
-- New query, on the TEST project first, and press Run. Safe to run once.
--
-- Rules this enforces (Row Level Security, checked by the database itself):
--   * Only signed-in users can read anything; nothing is public to anon.
--   * You can only create or edit your own rows.
--   * New posts and comments start "pending"; only the server (moderation)
--     can make them "visible". Users can't change status themselves.
--   * Reports are write-only for users; only admins can read them.
--   * Posts and comments from people you've blocked are hidden from you.
--   * 3 reports from different people auto-hide a post or comment.
--   * Deleting an account deletes everything that user created (cascade).
--   * Subscriptions are written only by the server after Apple verifies a
--     purchase; users can read their own.
--   * No coordinates are stored with posts: they point at a spot or road id.

-- ---------------------------------------------------------------- helpers

create table public.admins (
  user_id uuid primary key references auth.users (id) on delete cascade
);
alter table public.admins enable row level security;
-- No policies: nobody can read or change admins through the API.
-- Add yourself later in the SQL Editor: insert into admins values ('<your user id>');

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admins where user_id = auth.uid());
$$;

create type public.mod_status as enum ('pending', 'visible', 'hidden');

-- ---------------------------------------------------------------- profiles

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  handle text unique not null check (handle ~ '^[A-Za-z0-9_]{3,20}$'),
  car text check (char_length(car) <= 60),
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

create policy "signed-in users read profiles" on public.profiles
  for select to authenticated using (true);
create policy "create own profile" on public.profiles
  for insert to authenticated with check (id = auth.uid());
create policy "edit own profile" on public.profiles
  for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

-- ---------------------------------------------------------------- blocks

create table public.blocks (
  blocker uuid not null references auth.users (id) on delete cascade,
  blocked uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked),
  check (blocker <> blocked)
);
alter table public.blocks enable row level security;

create policy "see own blocks" on public.blocks
  for select to authenticated using (blocker = auth.uid());
create policy "block someone" on public.blocks
  for insert to authenticated with check (blocker = auth.uid());
create policy "unblock someone" on public.blocks
  for delete to authenticated using (blocker = auth.uid());

create or replace function public.is_blocked(author uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from blocks where blocker = auth.uid() and blocked = author);
$$;

-- ---------------------------------------------------------------- posts

create table public.posts (
  id uuid primary key default gen_random_uuid(),
  author uuid not null default auth.uid() references auth.users (id) on delete cascade,
  spot_id text,
  road_id text,
  caption text check (char_length(caption) <= 500),
  photo_key text not null,          -- object key in the R2 bucket
  thumb_key text,
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now(),
  check (spot_id is not null or road_id is not null)
);
create index posts_spot on public.posts (spot_id, created_at desc);
create index posts_road on public.posts (road_id, created_at desc);
alter table public.posts enable row level security;

create policy "read visible posts, and your own" on public.posts
  for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "create own pending post" on public.posts
  for insert to authenticated with check (author = auth.uid() and status = 'pending');
create policy "edit own post" on public.posts
  for update to authenticated using (author = auth.uid()) with check (author = auth.uid());
create policy "delete own post" on public.posts
  for delete to authenticated using (author = auth.uid() or public.is_admin());
-- Users may only change the caption; status and keys are server-only.
revoke update on public.posts from authenticated;
grant update (caption) on public.posts to authenticated;

-- ---------------------------------------------------------------- comments

create table public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts (id) on delete cascade,
  author uuid not null default auth.uid() references auth.users (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1000),
  status public.mod_status not null default 'pending',
  created_at timestamptz not null default now()
);
create index comments_post on public.comments (post_id, created_at);
alter table public.comments enable row level security;

create policy "read visible comments, and your own" on public.comments
  for select to authenticated
  using ((status = 'visible' and not public.is_blocked(author)) or author = auth.uid() or public.is_admin());
create policy "create own pending comment" on public.comments
  for insert to authenticated with check (author = auth.uid() and status = 'pending');
create policy "delete own comment" on public.comments
  for delete to authenticated using (author = auth.uid() or public.is_admin());
revoke update on public.comments from authenticated;

-- ---------------------------------------------------------------- reactions

create table public.reactions (
  post_id uuid not null references public.posts (id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  emoji text not null check (emoji in ('🔥', '😍', '🏁', '👏', '😂')),
  created_at timestamptz not null default now(),
  primary key (post_id, user_id, emoji)
);
alter table public.reactions enable row level security;

create policy "read reactions" on public.reactions
  for select to authenticated using (true);
create policy "react" on public.reactions
  for insert to authenticated with check (user_id = auth.uid());
create policy "unreact" on public.reactions
  for delete to authenticated using (user_id = auth.uid());

-- ---------------------------------------------------------------- reports

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter uuid not null default auth.uid() references auth.users (id) on delete cascade,
  target_type text not null check (target_type in ('post', 'comment', 'profile')),
  target_id uuid not null,
  reason text not null check (reason in ('spam', 'nudity', 'violence', 'harassment', 'doxxing', 'illegal', 'other')),
  details text check (char_length(details) <= 500),
  created_at timestamptz not null default now(),
  unique (reporter, target_type, target_id)
);
alter table public.reports enable row level security;

create policy "file a report" on public.reports
  for insert to authenticated with check (reporter = auth.uid());
create policy "admins read reports" on public.reports
  for select to authenticated using (public.is_admin());

-- 3 reports from different people hide the post or comment until reviewed.
create or replace function public.auto_hide() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(distinct reporter) from reports
      where target_type = new.target_type and target_id = new.target_id) >= 3 then
    if new.target_type = 'post' then
      update posts set status = 'hidden' where id = new.target_id;
    elsif new.target_type = 'comment' then
      update comments set status = 'hidden' where id = new.target_id;
    end if;
  end if;
  return new;
end $$;
create trigger reports_auto_hide after insert on public.reports
  for each row execute function public.auto_hide();

-- ---------------------------------------------------------------- subscriptions

create table public.subscriptions (
  user_id uuid primary key references auth.users (id) on delete cascade,
  product_id text not null,
  original_transaction_id text unique not null,
  expires_at timestamptz,
  status text not null check (status in ('active', 'grace', 'expired', 'revoked')),
  updated_at timestamptz not null default now()
);
alter table public.subscriptions enable row level security;

create policy "read own subscription" on public.subscriptions
  for select to authenticated using (user_id = auth.uid());
-- No insert/update policies: only server functions (secret key) write here.

-- ---------------------------------------------------------------- account deletion
-- Apple requires in-app account deletion. Deleting the auth user cascades to
-- every table above. The "delete-account" Edge Function also removes the
-- user's photos from R2.

-- Anonymous (signed-out) visitors get nothing.
revoke all on all tables in schema public from anon;
