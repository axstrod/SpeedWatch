#!/bin/bash
# Makes a scratch Postgres with a stand-in for Supabase's auth and storage and
# every migration loaded, then runs one test: scratch.sh photo_feed.py
# Nothing here touches the live database.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; D="$(mktemp -d)"; PORT="${PORT:-5599}"
BIN="$(ls -d /usr/lib/postgresql/*/bin | tail -1)"
AS=(); if [ "$(id -u)" = 0 ]; then chown postgres "$D"; AS=(runuser -u postgres --); fi
"${AS[@]}" "$BIN/initdb" -D "$D/db" -U postgres -A trust >/dev/null
"${AS[@]}" "$BIN/pg_ctl" -D "$D/db" -o "-p $PORT -k $D -c listen_addresses='' -c fsync=off" -l "$D/log" -w start >/dev/null
trap '"${AS[@]}" "$BIN/pg_ctl" -D "$D/db" -m immediate stop >/dev/null; rm -rf "$D"' EXIT
export PSQL="psql -h $D -p $PORT -U postgres"
$PSQL -v ON_ERROR_STOP=1 -q <<'S'
create role anon; create role authenticated; create role service_role bypassrls;
create schema auth; create schema storage; create schema extensions;
create table auth.users (id uuid primary key default gen_random_uuid(), email text, is_anonymous boolean default true);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid default gen_random_uuid(), bucket_id text, name text, metadata jsonb, created_at timestamptz default now());
alter table storage.objects enable row level security;
create function storage.foldername(name text) returns text[] language sql immutable as $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
grant usage on schema public, auth, storage to anon, authenticated, service_role;
grant all on storage.objects to authenticated;
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
S
for f in "$HERE"/../migrations/*.sql; do
  $PSQL -v ON_ERROR_STOP=1 -q -f "$f" 2>&1 | grep -v NOTICE | sed "s|^|$(basename "$f"): |" || true
done
case "$1" in *.py) python3 "$HERE/$1";; *) $PSQL -q -f "$HERE/$1";; esac
