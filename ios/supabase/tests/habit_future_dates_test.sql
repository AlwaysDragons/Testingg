-- Habit check-offs can't be dated in the future; last_7 ignores future logs.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_create_area('Health', 'habits', null, null);
select ai_upsert_item('{"area":"Health","title":"Run","recurrence":"FREQ=DAILY"}')->'item'->>'id' as hid \gset
do $$ begin perform ai_log_habit((select id from items where title = 'Run'), current_date + 3); raise exception 'FAIL: logged'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: future date rejected (%)', sqlerrm; end $$;
select pg_temp.ok((select count(*) from logs) = 0, 'nothing logged');
select pg_temp.ok((ai_log_habit(:'hid', current_date - 1)->'streak'->>'current')::int = 1, 'past date still works');
-- A future-dated log written directly (e.g. by a device with a wrong clock) doesn't inflate last_7.
insert into logs (area_id, item_id, data, logged_at) select area_id, id, '{"habit":true}', now() + interval '3 days' from items where title = 'Run';
select pg_temp.ok((ai_habit_streak(:'hid')->>'last_7')::int = 1, 'last_7 ignores future logs');
select pg_temp.ok((ai_log_habit(:'hid')->'streak'->>'last_7')::int = 2, 'today counts');
