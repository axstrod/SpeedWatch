-- Checks for 0021_courses.sql. Run on a scratch database with every migration
-- applied, never on the live one. Rolls everything back.
\set ON_ERROR_STOP 1
begin;
create schema t; grant usage on schema t to authenticated, anon;
create function t.act(u int) returns void language sql as $$
  select set_config('request.jwt.claim.sub', ('00000000-0000-0000-0000-' || lpad(u::text, 12, '0')), true) $$;
create function t.uid(u int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-' || lpad(u::text, 12, '0'))::uuid $$;
create function t.refused(q text, why text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm ilike '%' || why || '%' then raise notice 'ok refused: %', why; return; end if;
    raise exception 'refused for the wrong reason: % (wanted %)', sqlerrm, why;
  end;
  raise exception 'should have been refused: %', why;
end $$;
create function t.want(ok boolean, what text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FAILED: %', what; end if; raise notice 'ok: %', what; end $$;
create function t.pub(n int, title text default 'Hicks to Alamitos', line text default '[[37.20,-121.88],[37.18,-121.87],[37.16,-121.84]]')
returns uuid language sql as $$
  select publish_course(t.uid(1000 + n), title, 'Nice one', line::jsonb, '[[37.20,-121.88],[37.16,-121.84]]', 10, 40, 1500) $$;

insert into app_settings (key, value) values ('auto_approve', 'true') on conflict (key) do update set value = 'true';
insert into auth.users (id) select t.uid(g) from generate_series(1, 40) g;
insert into profiles (id, handle) select t.uid(g), 'driver_' || g from generate_series(1, 39) g;    -- 40 has no handle
insert into subscriptions (original_transaction_id, user_id, product_id, status, expires_at)
  values ('p1', t.uid(1), 'com.axstrod.CurveCrew.premium.monthly', 'active', now() + interval '9 days'),
         ('p2', t.uid(2), 'com.axstrod.CurveCrew.premium.monthly', 'active', now() - interval '1 day'),
         ('p40', t.uid(40), 'com.axstrod.CurveCrew.premium.lifetime', 'active', null);

set local role authenticated;
select t.refused('select * from courses', 'permission denied');
select t.refused('select * from course_efforts', 'permission denied');
select t.refused('select valid_points(''[]'', 0, 1)', 'permission denied');
select t.refused('select * from course_publish_counts', 'permission denied');
-- Three free, counted for good; Premium that ran out yesterday is the same as none.
select t.act(2);
select t.want(free_course_publishes_left() = 3, 'three free to start');
select t.pub(1) as f \gset
select t.want(t.pub(1) = :'f' and free_course_publishes_left() = 2, 'a retry does not use up a free one');
select unpublish_course(:'f');
select t.want(free_course_publishes_left() = 2, 'taking one down does not give it back');
select t.pub(2), t.pub(3) as g \gset
select t.refused('select t.pub(4)', 'more needs Premium');
select t.want(t.pub(3) = :'g', 'a retry of the last free one still works');
select t.want(free_course_publishes_left() = 0, 'none left');
select unpublish_course(id) from course_feed(37.3, -121.9);
select t.act(40); select t.refused('select t.pub(1)', 'pick a handle');
select t.act(1);
select t.refused($q$select t.pub(1, line => '[[37.2,-121.8]]')$q$, 'can''t be published');
select t.refused($q$select t.pub(1, line => '[[37.2,-121.8],[97,-121.8]]')$q$, 'can''t be published');
select t.refused($q$select t.pub(1, line => '[[37.2,-121.8],["x",-121.8]]')$q$, 'can''t be published');
select t.refused($q$select t.pub(1, line => '{"a":1}')$q$, 'can''t be published');
select t.refused($q$select t.pub(1, title => ' a ')$q$, 'check constraint');
select t.refused($q$select t.pub(1, title => 'fuuuck this road')$q$, 'words we don''t allow');
select t.want(free_course_publishes_left() is null, 'no limit with Premium');
select t.pub(1) as c \gset
select t.want(t.pub(1) = :'c', 'publishing twice gives the same drive');
select t.want((select count(*) = 1 and bool_and(status = 'visible') and bool_and(local_id is not null) from course_feed(37.3, -121.9)), 'author sees it once');

select t.act(3);
select t.want((select local_id is null and record is null and handle = 'driver_1' and away between 1 and 15 from course_feed(37.3, -121.9)), 'others see it, no record yet');
select t.want((select count(*) = 0 from course_feed(34, -118)), 'not shown far away');
select t.want((select jsonb_array_length(line) = 3 from course_route(:'c')), 'the road loads');

-- Runs
select t.refused(format('select submit_course_effort(%L, 94.6, 40, now())', :'c'), 'can''t be right');
select t.refused(format('select submit_course_effort(%L, 90, 4, now())', :'c'), 'can''t be right');
select t.refused(format('select submit_course_effort(%L, 90, 40, now() - interval ''15 days'')', :'c'), 'too old');
select t.refused(format('select submit_course_effort(%L, 90, 40, now() + interval ''1 hour'')', :'c'), 'too old');
select t.refused(format('select submit_course_effort(%L, 90, 40, now())', t.uid(5)), 'isn''t published');
select t.want((submit_course_effort(:'c', 85.04, 40, now() - interval '3 hours') ->> 'record')::boolean, 'first run holds the record');
select t.want((submit_course_effort(:'c', 85.04, 40, now() - interval '3 hours') ->> 'record') = 'false', 'the same run again changes nothing');
select t.refused(format('select submit_course_effort(%L, 90, 40, now() - interval ''2 hours 55 minutes'')', :'c'), 'too soon');
select t.act(4);
select t.want((submit_course_effort(:'c', 85.0, 40, now() - interval '2 hours') ->> 'record') = 'false', 'a tie does not take the record');
select t.want((select array_agg(handle order by place) = array['driver_3', 'driver_4'] from course_board(:'c')), 'the earlier score stays ahead');
select t.want((select x ->> 'record' = 'true' and x ->> 'old_record' = '85.0' and x ->> 'place' = '1' and x ->> 'mine_before' = 'false'
               from submit_course_effort(:'c', 85.1, 40, now() - interval '1 hour') x), 'beating it takes the record');
select t.want((submit_course_effort(:'c', 70, 40, now()) ->> 'best') = '85.1', 'a worse run keeps your best');
select t.act(3);
select t.want((select record = 85.1 and record_handle = 'driver_4' and my_best = 85.0 and drivers = 2 from course_feed(37.3, -121.9)), 'feed shows the record');

-- Top 25 plus me
reset role;
insert into course_efforts (course_id, user_id, best, last_finished) select :'c', t.uid(g), 50 + g, now() from generate_series(5, 34) g;
set local role authenticated;
select t.act(5);
select t.want((select count(*) = 26 and max(place) = 32 and max(people) = 32 from course_board(:'c')), 'top 25 plus my own place');
select remove_course_effort(:'c');
select t.want((select count(*) = 25 from course_board(:'c')), 'I can take my score off');

-- Blocks
select t.act(4); insert into blocks (blocker, blocked) values (auth.uid(), t.uid(3));
select t.act(3);
select t.want((select record = 85.1 and record_handle is null from course_feed(37.3, -121.9)), 'blocked holder has no name');
select t.want((select count(*) = 0 from course_board(:'c') where handle = 'driver_4'), 'blocked person not on the board');
insert into blocks (blocker, blocked) values (auth.uid(), t.uid(1));
select t.want((select count(*) = 0 from course_feed(37.3, -121.9)) and (select count(*) = 0 from course_route(:'c')), 'blocked author''s drives are gone');
select t.refused(format('select submit_course_effort(%L, 90, 40, now())', :'c'), 'isn''t published');

-- Cheaters
reset role; insert into driver_board_removed (user_id) values (t.uid(4)); set local role authenticated;
select t.act(6);
select t.want((select record = 85.0 from course_feed(37.3, -121.9)), 'removed person''s record is gone');

-- Only the author takes it down
select unpublish_course(:'c');
select t.want((select count(*) = 1 from course_feed(37.3, -121.9)), 'others can''t take it down');

-- Reports: three people on two networks hide it
select set_config('request.headers', '{"x-real-ip":"1.1.1.1"}', true);
select t.act(6); insert into reports (target_type, target_id, reason) values ('course', :'c', 'other');
select t.act(7); insert into reports (target_type, target_id, reason) values ('course', :'c', 'other');
select t.act(8); insert into reports (target_type, target_id, reason) values ('course', :'c', 'other');
select t.want((select count(*) = 1 from course_feed(37.3, -121.9)), 'one network can''t hide it');
select set_config('request.headers', '{"x-real-ip":"2.2.2.2"}', true);
select t.act(9); insert into reports (target_type, target_id, reason) values ('course', :'c', 'other');
select t.want((select count(*) = 0 from course_feed(37.3, -121.9)), 'enough reports hide it');
select t.refused(format('select submit_course_effort(%L, 60, 40, now() + interval ''5 minutes'')', :'c'), 'isn''t published');
select t.act(1);
select t.want((select status = 'hidden' from course_feed(37.3, -121.9)), 'the author still sees it, marked hidden');
select t.want(t.pub(1) = :'c' and (select status = 'hidden' from course_feed(37.3, -121.9)), 'publishing again doesn''t unhide it');
select unpublish_course(:'c');
select t.want((select count(*) = 0 from course_feed(37.3, -121.9)), 'the author takes it down');

-- Without auto-approve it waits for review
reset role; update app_settings set value = 'false' where key = 'auto_approve'; set local role authenticated;
select t.pub(2) as d \gset
select t.act(10); select t.want((select count(*) = 0 from course_feed(37.3, -121.9)), 'waits for review');
select t.act(1);
select t.refused('select t.pub(g) from generate_series(3, 14) g', 'slow down');

select set_config('request.jwt.claim.sub', '', true);
select t.want((select count(*) = 0 from course_feed(37.3, -121.9)), 'signed out sees nothing');
set local role anon;
select t.refused('select * from course_feed(37, -121)', 'permission denied');
reset role;
delete from profiles where id = t.uid(1);
select t.want((select count(*) = 0 from courses), 'deleting the account deletes its drives');
rollback;
