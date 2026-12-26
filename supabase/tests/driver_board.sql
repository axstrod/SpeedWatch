-- Checks for 0019_driver_board.sql. Run on a scratch database with every
-- migration applied, never on the live one. Rolls everything back.
\set ON_ERROR_STOP 1
begin;
create schema t; grant usage on schema t to authenticated, anon;
create function t.act(u int) returns void language sql as $$
  select set_config('request.jwt.claim.sub', ('00000000-0000-0000-0000-' || lpad(u::text, 12, '0')), true) $$;
create function t.uid(u int) returns uuid language sql as $$ select ('00000000-0000-0000-0000-' || lpad(u::text, 12, '0'))::uuid $$;
create function t.refused(q text, why text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm like '%' || why || '%' then return; end if;
    raise exception 'refused for the wrong reason: % (wanted %)', sqlerrm, why;
  end;
  raise exception 'should have been refused: %', why;
end $$;
create function t.want(ok boolean, what text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FAILED: %', what; end if; raise notice 'ok: %', what; end $$;

insert into auth.users (id) select t.uid(g) from generate_series(1, 70) g;
insert into profiles (id, handle) select t.uid(g), 'driver_' || g from generate_series(1, 69) g;  -- 70 has no handle
select date_trunc('week', now())::date - 7 as last \gset
select date_trunc('week', now())::date as this \gset

set local role authenticated;
select t.refused('select * from driver_weeks', 'permission denied');
select t.refused('insert into driver_weeks values (auth.uid(), current_date, 1, 1, 1)', 'permission denied');
select t.act(70);
select t.refused(format('select submit_driver_week(%L, 10, 1800, 1, 90, 1, 10)', :'last'), 'pick a handle');
select t.act(1);
select t.refused(format('select submit_driver_week(%L, 100, 1800, 3, 90, 3, 30)', :'last'), 'too many miles for the time');
select t.refused(format('select submit_driver_week(%L, 100, 604801, 3, 90, 3, 30)', :'last'), 'more driving than');
select t.refused(format('select submit_driver_week(%L, 10, 1800, 3, 90, 3, 5)', (:'last'::date + 1)), 'only this week');
select t.refused(format('select submit_driver_week(%L, 10, 1800, 3, 90, 3, 5)', (:'this'::date + 7)), 'only this week');
select t.refused(format('select submit_driver_week(%L, 10, 1800, 3, 90, 3, 5)', (:'this'::date - 21)), 'only this week');
select t.refused(format('select submit_driver_week(%L, 30, 3600, 3, 101, 3, 30)', :'last'), 'check constraint');
select t.refused(format('select submit_driver_week(%L, 30, 3600, 3, 90, 4, 30)', :'last'), 'check constraint');

select submit_driver_week(:'last', 40, 7200, 4, 91.24, 4, 40);
select t.refused(format('select submit_driver_week(%L, 140, 72000, 5, 91, 5, 140)', :'last'), 'since the last update');
select submit_driver_week(:'last', 40, 7200, 4, 91.24, 4, 40);
select t.act(2); select submit_driver_week(:'last', 300, 36000, 9, 80, 9, 280);
select t.act(3); select submit_driver_week(:'last', 12, 1800, 3, 99, 3, 12);     -- too few miles for smoothness
select t.act(4); select submit_driver_week(:'last', 90, 9000, 2, 99, 2, 90);     -- too few drives
select t.act(5); select submit_driver_week(:'last', 60, 9000, 4, null, 0, 0);    -- nothing scored
select t.act(6); select submit_driver_week(:'last', 50, 9000, 4, 91.2, 4, 50);   -- ties with 1

select t.act(2);
select t.want((select array_agg(handle || ':' || place) from driver_board('smooth', :'last'))
                    = array['driver_6:1', 'driver_1:1', 'driver_2:3'], 'smoothness order, ties share a place, short weeks left out');
select t.want((select handle from driver_board('miles', :'last') limit 1) = 'driver_2', 'most miles first');
select t.want((select count(*) from driver_board('smooth', null)) = 0, 'no all-time smoothness');
select t.want((select count(*) from driver_board('speed', :'last')) = 0, 'no speed board');
select t.want((select count(*) from driver_board('miles', :'this')) = 0, 'a new week starts empty');

-- All time adds weeks up.
reset role;
insert into driver_weeks (user_id, week_start, miles, seconds, drives) values (t.uid(1), :'last'::date - 70, 500, 60000, 5);
set local role authenticated;
select t.want((select array_agg(handle || ':' || miles) from (select * from driver_board('miles', null) limit 2) x)
                    = array['driver_1:540.0', 'driver_2:300.0'], 'all-time miles add up');

-- Blocks hide people without moving anyone's place.
select t.act(1);
insert into blocks (blocker, blocked) values (auth.uid(), t.uid(6));
select t.want((select array_agg(handle || ':' || place) from driver_board('smooth', :'last')) = array['driver_1:1', 'driver_2:3'], 'blocked person hidden');
select t.act(6);
select t.want(not exists (select 1 from driver_board('smooth', :'last') where handle = 'driver_1'), 'hidden both ways');

-- Below 50th you still see yourself.
reset role;
insert into driver_weeks (user_id, week_start, miles, seconds, drives)
  select t.uid(g), :'last', 1000 + g, 90000, 5 from generate_series(8, 69) g;
insert into driver_board_removed (user_id) values (t.uid(69));
set local role authenticated;
select t.act(3);
select t.want((select count(*) from driver_board('miles', :'last')) = 51, 'top 50 plus me');
select t.want((select place = people and people = 67 from driver_board('miles', :'last') where is_me), 'my own place, out of everyone');
select t.want(not exists (select 1 from driver_board('miles', :'last') where handle = 'driver_69'), 'removed person is gone');

select leave_driver_board();
select t.want(not exists (select 1 from driver_board('miles', null) where is_me), 'leaving takes you off');
select t.want((select count(*) from driver_board('miles', :'last')) = 50, 'leaving only removes you');
select set_config('request.jwt.claim.sub', '', true);
select t.want((select count(*) from driver_board('miles', :'last')) = 0, 'signed out sees nothing');
set local role anon;
select t.refused('select * from driver_board(''miles'', null)', 'permission denied');
reset role;
delete from profiles where id = t.uid(2);
select t.want(not exists (select 1 from driver_weeks where user_id = t.uid(2)), 'deleting the account deletes the totals');
rollback;
