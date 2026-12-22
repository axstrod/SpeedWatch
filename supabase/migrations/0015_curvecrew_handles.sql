-- CurveCrew backend, migration 0015: the app is now called CurveCrew, so
-- reserve that name too. Paste into Supabase > SQL Editor > New query, Run once.

-- Same pattern as Community.reservedHandle in the app.
alter table public.profiles drop constraint handle_not_reserved;
alter table public.profiles add constraint handle_not_reserved check (
  lower(handle) !~ '^(speed_?watch.*|curve_?crew.*|admin.*|official.*|support|help|moderators?|mods?|staff|team|security|system|root|null|undefined)$'
);
