-- Phase 21 edit tools tests. Run on a fresh DB with all migrations.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
create or replace function pg_temp.fails(q text, msg text) returns void language plpgsql as $$ begin execute q; raise exception 'FAIL: % (no error)', msg; exception when others then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_create_area('Gym', 'gym', null);
update areas set config = '{"locked": true, "hero_metric": "bodyweight"}' where name = 'Gym';
-- areas
select ai_update_area('gym', '{"config": {"weekly_target": 5, "locked": false}, "pinned": true}');
select pg_temp.ok((select (config->>'weekly_target')::int = 5 and (config->>'locked')::boolean and pinned from areas where name = 'Gym'), 'config merged, locked untouched, pinned');
select ai_update_area('gym', '{"config": {"hero_metric": null}, "name": "Lifting", "color": "#33AA55"}');
select pg_temp.ok((select not (config ? 'hero_metric') and name = 'Lifting' and color = '#33AA55' from areas where kind = 'gym'), 'null removes key, rename, color');
select pg_temp.fails($$select ai_update_area('lifting', '{"color": "red"}')$$, 'bad color rejected');
select ai_create_area('Home', 'custom', null);
select pg_temp.fails($$select ai_update_area('home', '{"name": "lifting"}')$$, 'duplicate area name rejected');
-- interactions
select ai_log_interaction('{"person": "Jake", "note": "bowling", "happened_at": "2026-12-10T19:00:00Z"}');
select ai_log_interaction('{"person": "Jake", "note": "gym", "happened_at": "2026-12-18T19:00:00Z"}');
select ai_update_interaction((select id from interactions where note = 'gym'), '{"happened_at": "2026-12-08T19:00:00Z", "note": "lifted"}');
select pg_temp.ok((select last_contacted = '2026-12-10T19:00:00Z' from people where name = 'Jake'), 'moving a date updates last_contacted');
select ai_delete_interaction((select id from interactions where note = 'bowling'));
select pg_temp.ok((select last_contacted = '2026-12-08T19:00:00Z' from people where name = 'Jake'), 'delete updates last_contacted');
select pg_temp.fails($$select ai_delete_interaction(gen_random_uuid())$$, 'unknown interaction');
select ai_delete_person('jake');
select pg_temp.ok((select count(*) from people) = 0 and (select count(*) from interactions) = 0, 'person and history deleted');
select pg_temp.fails($$select ai_delete_person('nobody')$$, 'unknown person');
-- metrics
select ai_record_metric('lifting', 'bodyweight', 85, 'kg');
update metrics set recorded_at = now() - interval '1 day';
select ai_record_metric('lifting', 'bodyweight', 84, 'kg');
select ai_correct_metric('Bodyweight', 80, null, null, ((now() - interval '1 day') at time zone ai_tz())::date);
select pg_temp.ok((select array_agg(value order by recorded_at) from metrics) = '{80,84}', 'correct targets the right day');
select ai_delete_metric('bodyweight');
select pg_temp.ok((select array_agg(value) from metrics) = '{80}', 'delete removes newest');
select pg_temp.fails($$select ai_correct_metric('sleep', 7)$$, 'unknown metric');
-- logs
select ai_log_entry('lifting', 'felt strong');
select ai_update_log((select id from logs), '{"note": "felt great"}');
select pg_temp.ok((select note from logs) = 'felt great', 'log edited');
select ai_delete_log((select id from logs));
select pg_temp.ok((select count(*) from logs) = 0, 'log deleted');
-- RLS
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
select pg_temp.fails($$select ai_update_area('lifting', '{"pinned": false}')$$, 'other user cannot edit area');
select pg_temp.fails($$select ai_correct_metric('bodyweight', 1)$$, 'other user cannot edit metric');
-- nested config merge keeps sibling targets
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_update_area('home', '{"config": {"targets": {"water_ml": 3000, "protein_g": 150}}}');
select ai_update_area('home', '{"config": {"targets": {"protein_g": 180, "water_ml": null}}}');
select pg_temp.ok((select config->'targets' = '{"protein_g": 180}'::jsonb from areas where name = 'Home'), 'targets merged one level, null subkey removed');
select ai_log_interaction('{"person": "Sam", "note": "call"}');
select pg_temp.fails($$select ai_update_interaction((select id from interactions where note = 'call'), '{"happened_at": "2099-01-01T00:00:00Z"}')$$, 'future hangout date rejected');
