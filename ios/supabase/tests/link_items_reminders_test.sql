-- To-dos and their reminders finish and reopen together.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_create_area('Home', 'tasks', null);
insert into items (area_id, title) values (ai_area_id('Home'), 'Pay rent');
insert into reminders (title, remind_at, item_id, sync_status) select 'Pay rent', now() + interval '1 hour', id, 'synced' from items where title = 'Pay rent';
update items set status = 'done' where title = 'Pay rent';
select pg_temp.ok((select completed_at is not null and sync_status = 'pending_push' from reminders where title = 'Pay rent'), 'finishing the to-do completes its reminder (and pushes to Apple)');
update items set status = 'not_started' where title = 'Pay rent';
select pg_temp.ok((select completed_at is null from reminders where title = 'Pay rent'), 'reopening the to-do reopens the reminder');
update reminders set completed_at = now() where title = 'Pay rent';
select pg_temp.ok((select status = 'done' and completed_at is not null from items where title = 'Pay rent'), 'completing the reminder finishes the to-do');
update reminders set completed_at = null where title = 'Pay rent';
select pg_temp.ok((select status from items where title = 'Pay rent') = 'in_progress', 'reopening the reminder reopens the to-do');
-- repeating reminder and habit items are left alone
insert into items (area_id, title, recurrence) values (ai_area_id('Home'), 'Water plants', 'FREQ=WEEKLY');
insert into reminders (title, remind_at, item_id) select 'Water plants', now(), id from items where title = 'Water plants';
update reminders set completed_at = now() where title = 'Water plants';
select pg_temp.ok((select status from items where title = 'Water plants') <> 'done', 'habit item not marked done by its reminder');
insert into items (area_id, title) values (ai_area_id('Home'), 'Stretch');
insert into reminders (title, remind_at, item_id, repeat_rule) select 'Stretch', now(), id, 'FREQ=DAILY' from items where title = 'Stretch';
update items set status = 'done' where title = 'Stretch';
select pg_temp.ok((select completed_at is null from reminders where title = 'Stretch'), 'repeating reminder not completed by its to-do');
-- unrelated reminders untouched
insert into reminders (title, remind_at) values ('Solo', now());
update items set status = 'done' where title = 'Pay rent';
select pg_temp.ok((select completed_at is null from reminders where title = 'Solo'), 'unlinked reminder untouched');
-- a Hevy workout ticks off the gym habit for its day, once
insert into items (area_id, title, recurrence) values (ai_area_id('Home'), 'Go to the gym', 'FREQ=DAILY');
insert into items (area_id, title, recurrence) values (ai_area_id('Home'), 'Read', 'FREQ=DAILY');
insert into workouts (hevy_id, title, started_at) values ('h1', 'Push day', now() - interval '2 days');
insert into workouts (hevy_id, title, started_at) values ('h2', 'Pull day', now() - interval '2 days' + interval '1 minute');
select pg_temp.ok((select count(*) from logs l join items i on i.id = l.item_id where i.title = 'Go to the gym') = 1, 'workout logs the gym habit once per day');
select pg_temp.ok(not exists (select 1 from logs l join items i on i.id = l.item_id where i.title = 'Read'), 'other habits untouched');
update items set data = data || '{"auto_log":"workout"}' where title = 'Read';
update items set data = data || '{"auto_log":"off"}' where title = 'Go to the gym';
insert into workouts (hevy_id, title, started_at) values ('h3', 'Legs', now());
select pg_temp.ok((select count(*) from logs l join items i on i.id = l.item_id where i.title = 'Read') = 1, 'opt-in habit logged');
select pg_temp.ok((select count(*) from logs l join items i on i.id = l.item_id where i.title = 'Go to the gym') = 1, 'opt-out respected');
