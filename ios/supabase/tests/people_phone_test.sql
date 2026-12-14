\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select pg_temp.ok((ai_add_person('{"name":"Mrs. Lopez","phone":" 555-0101 "}')->'person'->>'phone') = '555-0101', 'phone saved (trimmed)');
select pg_temp.ok((ai_add_person('{"name":"mrs. lopez","notes":"Oak St"}')->'person'->>'phone') = '555-0101', 'update without phone keeps it');
select pg_temp.ok((ai_add_person('{"name":"Mrs. Lopez","phone":""}')->'person'->>'phone') is null, 'empty phone clears it');
select pg_temp.ok((ai_add_person('{"name":"Jake"}')->'person'->>'phone') is null, 'phone optional');
