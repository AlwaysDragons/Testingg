-- Tests for 20261027000016_auto_improve.sql. Run on a fresh DB with all migrations.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_create_area('Chores', 'tasks');

-- 1. reopen resets progress
select set_config('t.id', ai_upsert_item('{"area":"Chores","title":"Vacuum","status":"done"}')->'item'->>'id', false);
select pg_temp.ok((select progress from items where id = current_setting('t.id')::uuid) = 100, 'done item at 100');
select ai_upsert_item(jsonb_build_object('id', current_setting('t.id'), 'status', 'in_progress'));
select pg_temp.ok((select progress from items where id = current_setting('t.id')::uuid) = 0, 'reopened item back to 0');
select ai_upsert_item(jsonb_build_object('id', current_setting('t.id'), 'status', 'done'));
select ai_upsert_item(jsonb_build_object('id', current_setting('t.id'), 'status', 'in_progress', 'progress', 60));
select pg_temp.ok((select progress from items where id = current_setting('t.id')::uuid) = 60, 'explicit progress on reopen kept');

-- 2. default dates follow the user's timezone
insert into user_settings(user_id, timezone) values (auth.uid(), 'Pacific/Kiritimati') on conflict (user_id) do update set timezone = excluded.timezone;
insert into checkins(type, mood) values ('morning', 3);
select pg_temp.ok((select date from checkins order by created_at desc limit 1) = (now() at time zone 'Pacific/Kiritimati')::date, 'check-in default date is local (UTC+14)');
insert into journal_entries(content) values ('x');
select pg_temp.ok((select date from journal_entries order by created_at desc limit 1) = (now() at time zone 'Pacific/Kiritimati')::date, 'journal default date is local');

-- 3. renewal tomorrow: reminder is in the future, not 2 days ago
select ai_upsert_subscription(jsonb_build_object('name', 'Spotify', 'amount', 11, 'currency', 'USD', 'billing_cycle', 'monthly',
  'renews_on', ((now() at time zone ai_tz())::date + 1)::text));
select pg_temp.ok((select r.remind_at > now() from subscriptions s join reminders r on r.id = s.reminder_id where s.name = 'Spotify'),
  'renewal reminder is not in the past');

-- 4. habit nudges respect weekly cadence and grace
select ai_create_area('Habits', 'habits');
select ai_upsert_item('{"area":"Habits","title":"Floss","recurrence":"FREQ=DAILY"}');
select ai_upsert_item('{"area":"Habits","title":"Call grandma","recurrence":"FREQ=WEEKLY"}');
select ai_upsert_item('{"area":"Habits","title":"Stretch","recurrence":"FREQ=DAILY","data":{"grace":3}}');
update items set created_at = now() - interval '5 days' where title in ('Floss', 'Call grandma', 'Stretch');
select pg_temp.ok(exists (select 1 from jsonb_array_elements(ai_nudges()) n where n->>'text' like 'Floss:%'), 'daily habit nudged after 5 days');
select pg_temp.ok(not exists (select 1 from jsonb_array_elements(ai_nudges()) n where n->>'text' like 'Call grandma:%'), 'weekly habit not nudged after 5 days');
select pg_temp.ok(not exists (select 1 from jsonb_array_elements(ai_nudges()) n where n->>'text' like 'Stretch:%'), 'grace days respected');

-- 5. ending focus later with the real end time
select ai_create_area('Work', 'custom');
select ai_start_focus('Work', 25);
update logs set data = jsonb_set(data, '{started_at}', to_jsonb(now() - interval '40 minutes')) where data->>'focus' = 'true';
select pg_temp.ok((ai_end_focus_at(now() - interval '30 minutes')->>'minutes')::int = 10, 'focus ended at the saved time (10 min)');
select pg_temp.ok((ai_end_focus_at(now())->>'action') = 'none', 'nothing left to end');
select pg_temp.ok((ai_log_expense(5, '  ')->'metric'->'data'->>'category') = 'other', 'blank expense category becomes other');
do $$ declare v_id uuid; begin
  insert into items (area_id, title, recurrence) values (ai_area_id('Habits'), 'Long run', 'FREQ=WEEKLY') returning id into v_id;
  insert into logs (area_id, item_id, note, logged_at) select area_id, id, 'done', now() - interval '7 days' from items where id = v_id;
  insert into logs (area_id, item_id, note, logged_at) select area_id, id, 'done', now() - interval '14 days' from items where id = v_id;
  perform pg_temp.ok((ai_habit_streak(v_id)->>'current')::int = 2, 'weekly streak counts weeks, open week not a break');
  perform pg_temp.ok((ai_habit_streak(v_id)->>'done_today')::boolean = false, 'weekly habit not done this week');
  insert into logs (area_id, item_id, note) select area_id, id, 'done' from items where id = v_id;
  perform pg_temp.ok((ai_habit_streak(v_id)->>'current')::int = 3 and (ai_habit_streak(v_id)->>'done_today')::boolean, 'logged this week');
end $$;
insert into reminders (title, completed_at) select 'old ' || g, now() - (g || ' hours')::interval from generate_series(1, 250) g;
insert into reminders (title, remind_at) values ('Open one', now() + interval '1 day');
select pg_temp.ok(jsonb_array_length(ai_list_reminders(null, null, null, true)) = 200, 'list_reminders capped at 200');
select pg_temp.ok(ai_list_reminders(null, null, null, true) @> '[{"title": "Open one"}]', 'open reminders kept under the cap');
