-- BYDAY repeat rules. Run on a fresh DB with all migrations.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
-- 2026-12-14 is a Monday. Reminder Mon 09:00 New York, completed right after.
select pg_temp.ok(rrule_next('FREQ=WEEKLY;BYDAY=MO,WE,FR', '2026-12-14 09:00-05', '2026-12-14 09:05-05', 'America/New_York') = '2026-12-16 09:00-05', 'Mon -> Wed');
select pg_temp.ok(rrule_next('FREQ=WEEKLY;BYDAY=MO,WE,FR', '2026-12-18 09:00-05', '2026-12-18 09:05-05', 'America/New_York') = '2026-12-21 09:00-05', 'Fri -> next Mon');
select pg_temp.ok(rrule_next('FREQ=WEEKLY;BYDAY=MO,WE,FR', '2026-12-14 09:00-05', '2026-12-17 12:00-05', 'America/New_York') = '2026-12-18 09:00-05', 'overdue skips to the next future day');
select pg_temp.ok(rrule_next('FREQ=WEEKLY;INTERVAL=2;BYDAY=MO', '2026-12-14 09:00-05', '2026-12-14 09:05-05', 'America/New_York') = '2026-12-28 09:00-05', 'every other Monday');
select pg_temp.ok(rrule_next('FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TU', '2026-12-14 09:00-05', '2026-12-14 09:05-05', 'America/New_York') = '2026-12-15 09:00-05', 'interval 2: same week Tuesday first');
-- DST: 2027-03-14 US spring forward; wall clock stays 09:00.
select pg_temp.ok(rrule_next('FREQ=WEEKLY;BYDAY=MO', '2027-03-08 09:00-05', '2027-03-08 10:00-05', 'America/New_York') = '2027-03-15 09:00-04', 'DST keeps 09:00 local');
-- old rules unchanged
select pg_temp.ok(rrule_next('FREQ=WEEKLY', '2026-12-14 09:00-05', '2026-12-14 09:05-05', 'America/New_York') = '2026-12-21 09:00-05', 'plain weekly');
select pg_temp.ok(rrule_next('FREQ=MONTHLY', '2027-01-31 09:00-05', '2027-02-01 00:00-05', 'America/New_York') = '2027-02-28 09:00-05', 'monthly month-end');
select pg_temp.ok(rrule_next('FREQ=WEEKLY;BYDAY=XX', '2026-12-14 09:00-05', '2026-12-14 09:05-05', 'America/New_York') = '2026-12-21 09:00-05', 'bad BYDAY falls back to weekly');
select pg_temp.ok(rrule_next(null, now(), now(), 'UTC') is null, 'no rule');
