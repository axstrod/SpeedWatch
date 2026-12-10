-- SpeedWatch backend, migration 0002: photo storage, test-mode auto-approve,
-- account deletion, and links the app needs to show names on posts.
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once.

-- ---------------------------------------------------------------- names on posts
-- Posts and comments also point at the author's profile, so the app can show
-- the handle in one request. (You need a profile, i.e. a handle, to post.)
alter table public.posts
  add constraint posts_author_profile foreign key (author) references public.profiles (id) on delete cascade;
alter table public.comments
  add constraint comments_author_profile foreign key (author) references public.profiles (id) on delete cascade;

-- ---------------------------------------------------------------- settings
create table public.app_settings (
  key text primary key,
  value text not null
);
alter table public.app_settings enable row level security;
create policy "read settings" on public.app_settings for select to authenticated using (true);
-- TEST project only: posts go live at once, because the AI moderation
-- function isn't deployed yet. On the real project set this to 'false'.
insert into public.app_settings values ('auto_approve', 'true');

create or replace function public.auto_approve() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select value from app_settings where key = 'auto_approve') = 'true' then
    execute format('update %I set status = ''visible'' where id = $1', tg_table_name) using new.id;
  end if;
  return null;
end $$;
create trigger posts_auto_approve after insert on public.posts
  for each row execute function public.auto_approve();
create trigger comments_auto_approve after insert on public.comments
  for each row execute function public.auto_approve();

-- ---------------------------------------------------------------- photo storage
-- Private bucket: only signed-in users can view, and you can only upload into
-- your own folder (photos/<your user id>/...). 5 MB cap, JPEG only.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('photos', 'photos', false, 5242880, array['image/jpeg']);

create policy "signed-in users view photos" on storage.objects
  for select to authenticated using (bucket_id = 'photos');
create policy "upload into own folder" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "delete own photos" on storage.objects
  for delete to authenticated
  using (bucket_id = 'photos' and (storage.foldername(name))[1] = auth.uid()::text);

-- ---------------------------------------------------------------- account deletion
-- Apple requires deleting your account from inside the app. The app first
-- deletes your photos (storage API), then calls this. Removing the auth user
-- cascades to your profile, posts, comments, reactions, reports and blocks.
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  delete from auth.users where id = auth.uid();
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
