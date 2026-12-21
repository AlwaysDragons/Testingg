-- The Claude connector (mcp_call) refuses overloaded ai_* functions: every ai_* name must be unique.
-- Also: removing a person by name deletes their birthday reminder.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
select pg_temp.ok(not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.proname like 'ai\_%' group by p.proname having count(*) > 1), 'no overloaded ai_* functions');
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_add_person(jsonb_build_object('name', 'Nina', 'birthday', '1990-05-04'));
select pg_temp.ok((select reminder_id is not null from people where name = 'Nina'), 'birthday reminder created');
create temp table rid as select reminder_id from people where name = 'Nina';
select pg_temp.ok((mcp_call('ai_remove_person', '{"p_person":"nina"}')->>'action') = 'deleted', 'connector can remove a person by name');
select pg_temp.ok(not exists (select 1 from reminders where id = (select reminder_id from rid) and sync_status <> 'pending_delete'), 'birthday reminder removed too');
