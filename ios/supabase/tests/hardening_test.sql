-- 38_hardening.sql: no anon EXECUTE on public functions, signed-in calls still work, fixed search_path, FK indexes.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
select pg_temp.ok(not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prokind = 'f' and has_function_privilege('anon', p.oid, 'execute')
    and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
), 'anon can execute no public function');
select pg_temp.ok(has_function_privilege('authenticated', 'public.ai_get_context()', 'execute'), 'authenticated keeps ai_get_context');
select pg_temp.ok(has_function_privilege('authenticated', 'public.mcp_call(text, jsonb)', 'execute'), 'authenticated keeps mcp_call');
select pg_temp.ok(has_function_privilege('authenticated', 'public.next_birthday(date, date)', 'execute'), 'authenticated keeps next_birthday (used by ai_upcoming_birthdays)');
select pg_temp.ok(not has_function_privilege('authenticated', 'public.connector_key_user(text)', 'execute'), 'connector_key_user stays server-only');
select pg_temp.ok((select proconfig::text like '%search_path=%' from pg_proc where oid = 'public.set_updated_at()'::regprocedure), 'set_updated_at has a fixed search_path');
select pg_temp.ok((select proconfig::text like '%search_path=%' from pg_proc where oid = 'public.next_renewal(date, text, date)'::regprocedure), 'next_renewal has a fixed search_path');
select pg_temp.ok(public.next_birthday('1990-05-04', '2026-06-01') = '2027-05-04', 'next_birthday still works');
select pg_temp.ok(public.next_renewal('2026-01-15', 'monthly', '2026-03-01') = '2026-03-15', 'next_renewal still works');
select pg_temp.ok((select count(*) from pg_indexes where schemaname = 'public' and indexname in
  ('workouts_area_fk_idx', 'reminders_item_fk_idx', 'reminders_area_fk_idx', 'captures_routed_area_fk_idx',
   'captures_routed_item_fk_idx', 'subscriptions_area_fk_idx')) = 6, 'foreign key indexes exist');
-- A signed-in user's writes still fire the updated_at trigger.
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_create_area('Hardening test', 'custom', null, null);
update areas set icon = 'star' where name = 'Hardening test';
select pg_temp.ok((select updated_at >= created_at from areas where name = 'Hardening test'), 'updated_at trigger still runs');
reset role;
