-- Renewal reminder follows subscription price/cycle changes.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_upsert_subscription(jsonb_build_object('name', 'Netflix', 'amount', 10, 'renews_on', current_date + 10));
select pg_temp.ok((select notes from reminders) = '10.00 USD monthly', 'reminder notes on create');
update reminders set sync_status = 'synced';
select ai_upsert_subscription(jsonb_build_object('name', 'Netflix', 'amount', 15.5));
select pg_temp.ok((select notes from reminders) = '15.50 USD monthly', 'amount change refreshes notes');
select pg_temp.ok((select sync_status from reminders) = 'pending_push', 'changed reminder queued for push');
select pg_temp.ok((select count(*) from reminders) = 1, 'no duplicate reminder');
update reminders set sync_status = 'synced';
select ai_upsert_subscription(jsonb_build_object('name', 'Netflix', 'notes', 'shared'));
select pg_temp.ok((select sync_status from reminders) = 'synced', 'no-op change leaves reminder alone');
