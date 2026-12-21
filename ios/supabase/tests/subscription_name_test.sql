-- ai_upsert_subscription input validation.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
do $$ begin perform ai_upsert_subscription('{"name":"   ","amount":10}'); raise exception 'FAIL: saved'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: blank name rejected (%)', sqlerrm; end $$;
do $$ begin perform ai_upsert_subscription('{"amount":10}'); raise exception 'FAIL: saved'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: missing name rejected (%)', sqlerrm; end $$;
do $$ begin perform ai_upsert_subscription('{"name":"Gym"}'); raise exception 'FAIL: saved'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: new sub without amount rejected (%)', sqlerrm; end $$;
select pg_temp.ok((select count(*) from subscriptions) = 0, 'nothing saved');
select pg_temp.ok((ai_upsert_subscription('{"name":" Netflix ","amount":10}')->'subscription'->>'name') = 'Netflix', 'valid sub saved trimmed');
select pg_temp.ok((ai_upsert_subscription('{"name":"netflix","notes":"family"}')->'subscription'->>'amount')::numeric = 10, 'existing sub updates without amount');
select pg_temp.ok((select count(*) from subscriptions) = 1, 'still one sub');
