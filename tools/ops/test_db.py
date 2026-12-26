"""The data-loss check in db.py. Run: python3 tools/ops/test_db.py"""
import db

SAFE = ["create table a (id int); alter table a enable row level security;",
        "drop policy if exists p on a; create policy p on a using (true);",
        "create or replace function f() returns void language sql as $$ delete from a where id = 1 $$;",
        "drop function if exists f(); -- drop table a",
        "alter table a drop constraint if exists c; insert into a values ('truncate it');",
        "create trigger t before update on a for each row execute function f();"]
RISKY = ["drop table a;", "alter table a drop column b;", "alter table a drop b;", "TRUNCATE a;", "delete from a;",
         "update public.a set b = 1;", "do $$ begin delete from a; end $$;", "alter table a alter column b type text;"]
for sql in SAFE:
    assert not db.risky(sql), (sql, db.risky(sql))
for sql in RISKY:
    assert db.risky(sql), sql
print("ok")
