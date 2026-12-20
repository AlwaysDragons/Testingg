-- Starting a new focus session credits an overrun one with its planned time.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_create_area('Work', 'custom', null);
insert into logs (area_id, note, data) values (ai_area_id('Work'), 'Focus session',
  jsonb_build_object('focus', true, 'started_at', now() - interval '3 hours', 'planned_minutes', 25));
select ai_start_focus('Work', 30);
select pg_temp.ok((select (data->>'minutes')::int from logs where data ? 'ended_at') = 25, 'overrun session gets planned 25 min');
select pg_temp.ok((select count(*) from logs where data->>'focus' = 'true' and not (data ? 'ended_at')) = 1, 'one open session');
-- a session still within its plan ends at now
update logs set data = data || jsonb_build_object('started_at', now() - interval '10 minutes') where not (data ? 'ended_at');
select ai_start_focus('Work', 25);
select pg_temp.ok((select (data->>'minutes')::int from logs where data ? 'ended_at' order by logged_at desc limit 1) = 10, 'early restart credits real 10 min');
