-- CurveCrew backend, migration 0017: a word filter on everything people post
-- (App Review guideline 1.2 asks for one, next to reporting and blocking).
-- Text with slurs, threats or sexual language is refused before it's saved,
-- and the app shows the message below. It doesn't look at photos.
-- Paste into Supabase > SQL Editor > New query, Run once. Safe to re-run.
--
-- To add a word later:    insert into public.blocked_terms (term) values ('word');
-- To allow a word again:  delete from public.blocked_terms where term = 'word';
-- Write terms in lowercase, spelled normally: l33t spellings, stretched
-- letters and s p a c e d letters are matched for you.

create table if not exists public.blocked_terms (
  term text primary key check (term = lower(term) and term ~ '^[a-z ]{3,40}$'),
  -- true also matches inside longer words (handles have no spaces).
  anywhere boolean not null default false
);
-- No policies: nobody but the project owner can read or change the list.
alter table public.blocked_terms enable row level security;
revoke all on public.blocked_terms from anon, authenticated;

-- Left out on purpose because car people use them: tranny (transmission),
-- retard (ignition timing), dyke, cock, dick, white power (steering).
insert into public.blocked_terms (term, anywhere) values
  ('nigger', true), ('nigga', true), ('faggot', true), ('wetback', true),
  ('motherfucker', true), ('fuck', true), ('cocksucker', true),
  ('blowjob', true), ('heil hitler', true), ('sieg heil', true), ('siegheil', true), ('heilhitler', true),
  ('killyourself', true),
  ('fag', false), ('fags', false), ('kike', false), ('kikes', false), ('spic', false), ('spics', false),
  ('chink', false), ('chinks', false), ('gook', false), ('gooks', false), ('beaner', false), ('beaners', false),
  ('towelhead', false), ('raghead', false), ('cunt', false), ('cunts', false),
  ('whore', false), ('whores', false), ('slut', false), ('sluts', false), ('pussy', false),
  ('porn', false), ('porno', false), ('nudes', false), ('dildo', false), ('blow job', false), ('hand job', false),
  ('rape', false), ('raped', false), ('rapist', false), ('pedo', false), ('pedophile', false), ('child porn', false),
  ('kill yourself', false), ('kys', false), ('i will kill you', false), ('ill kill you', false),
  ('gas the jews', false), ('white supremacy', false)
on conflict (term) do nothing;

-- True when the text holds a blocked term, however it's dressed up.
create or replace function public.has_blocked_term(p_text text) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare plain text; leet text; t text;
begin
  if p_text is null or p_text = '' then return false; end if;
  plain := replace(replace(lower(p_text), '''', ''), '’', '');
  leet := translate(plain, '013457@$!', 'oieastasi');
  foreach t in array array[plain, leet] loop
    t := regexp_replace(t, '([a-z])\1{2,}', '\1', 'g');                     -- fuuuuck
    t := regexp_replace(t, '(?<=\m[a-z])[ ._*-]+(?=[a-z]\M)', '', 'g');     -- f u c k, f.u.c.k
    t := regexp_replace(t, '[^a-z0-9]+', ' ', 'g');                         -- punctuation and _ end a word
    if exists (select 1 from blocked_terms b
               where case when b.anywhere then position(b.term in t) > 0
                          else position(' ' || b.term || ' ' in ' ' || t || ' ') > 0 end) then
      return true;
    end if;
  end loop;
  return false;
end $$;
revoke all on function public.has_blocked_term(text) from public, anon, authenticated;

-- Trigger arguments are the columns to check. The message is shown to the user as is.
create or replace function public.content_filter() returns trigger
language plpgsql security definer set search_path = public as $$
declare r jsonb := to_jsonb(new); col text;
begin
  foreach col in array tg_argv loop
    if public.has_blocked_term(r ->> col) then
      raise exception 'That includes words we don''t allow here. Please change it and try again.'
        using errcode = 'P0001', hint = 'content_filter';
    end if;
  end loop;
  return new;
end $$;
revoke all on function public.content_filter() from public, anon, authenticated;

do $$
declare x record;
begin
  for x in select * from (values
    ('profiles',     array['handle', 'car']),
    ('posts',        array['caption']),
    ('comments',     array['body']),
    ('meet_events',  array['title', 'place', 'note']),
    ('car_shows',    array['name', 'venue', 'address', 'url', 'cost', 'note']),
    ('car_spots',    array['make', 'model', 'years', 'caption']),
    ('builds',       array['title', 'make', 'model', 'sheet']),
    ('trail_posts',  array['body']),
    ('road_hazards', array['note']),
    ('clubs',        array['name', 'description']),
    ('club_routes',  array['name', 'blurb', 'route']),
    ('convoys',      array['name'])
  ) as v(tbl, cols) loop
    execute format('drop trigger if exists %I on public.%I', x.tbl || '_content_filter', x.tbl);
    execute format('create trigger %I before insert or update of %s on public.%I for each row execute function public.content_filter(%s)',
      x.tbl || '_content_filter',
      (select string_agg(quote_ident(c), ', ') from unnest(x.cols) c), x.tbl,
      (select string_agg(quote_literal(c), ', ') from unnest(x.cols) c));
  end loop;
end $$;
