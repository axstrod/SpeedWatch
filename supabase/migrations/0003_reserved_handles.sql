-- SpeedWatch backend, migration 0003: reserved handles and case-insensitive
-- uniqueness, so nobody can pose as the app or as another user (JOHN vs john).
-- Paste into Supabase > SQL Editor > New query on the TEST project, Run once.

-- Same pattern as Community.reservedHandle in the app.
alter table public.profiles add constraint handle_not_reserved check (
  lower(handle) !~ '^(speed_?watch.*|admin.*|official.*|support|help|moderators?|mods?|staff|team|security|system|root|null|undefined)$'
);

-- "John" and "john" count as the same handle.
create unique index profiles_handle_lower on public.profiles (lower(handle));
