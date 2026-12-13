-- Review fixes (migration 20261027000015). Each block failed before the fix.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not coalesce(c, false) then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set timezone = 'UTC';   -- Supabase sessions run in UTC
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);

-- 1. Repeating reminders keep their local wall-clock time across DST.
update user_settings set timezone = 'Europe/Berlin';
do $$
declare v jsonb; v_id uuid;
begin
  v_id := (ai_create_reminder(jsonb_build_object('title', 'Daily pill', 'remind_at', '2027-03-27T09:00:00+01:00', 'repeat', 'FREQ=DAILY'))->'reminder'->>'id')::uuid;
  v := ai_complete_reminder(v_id);
  perform pg_temp.ok(v->>'action' = 'advanced', 'repeating reminder advanced');
  perform pg_temp.ok(((v->>'next')::timestamptz at time zone 'Europe/Berlin') = '2027-03-28 09:00',
    'daily 09:00 Berlin reminder stays 09:00 after spring-forward (got ' || ((v->>'next')::timestamptz at time zone 'Europe/Berlin')::text || ')');
  v_id := (ai_create_reminder(jsonb_build_object('title', 'Weekly review', 'remind_at', '2027-10-29T18:00:00+02:00', 'repeat', 'FREQ=WEEKLY'))->'reminder'->>'id')::uuid;
  v := ai_complete_reminder(v_id);
  perform pg_temp.ok(((v->>'next')::timestamptz at time zone 'Europe/Berlin') = '2027-11-05 18:00',
    'weekly 18:00 Berlin reminder stays 18:00 after fall-back');
end $$;

-- 2. Subscription renewals don't drift off the month end.
do $$
declare v jsonb;
begin
  perform pg_temp.ok(next_renewal('2026-01-31', 'monthly', '2026-04-10') = '2026-04-30', 'monthly Jan 31 rolls to Apr 30, not Apr 28');
  perform pg_temp.ok(next_renewal('2024-02-29', 'yearly', '2027-03-01') = '2028-02-29', 'yearly Feb 29 comes back to Feb 29 in leap years');
  perform pg_temp.ok(next_renewal('2026-03-01', 'weekly', '2026-03-10') = '2026-03-15', 'weekly still steps by 7 days');
  perform pg_temp.ok(next_renewal('2026-05-01', 'monthly', '2026-04-10') = '2026-05-01', 'future renewal unchanged');
end $$;

-- 3. A dismissed insight does not come back on the next recompute.
do $$
declare v_area uuid; v jsonb;
begin
  v_area := (ai_create_area('Health', 'custom')->'area'->>'id')::uuid;
  insert into metrics (area_id, name, value, unit, recorded_at)
  select v_area, 'bodyweight', 80, 'kg', now() - make_interval(days => d) from generate_series(1, 3) d
  union all
  select v_area, 'bodyweight', 82, 'kg', now() - make_interval(days => d) from generate_series(22, 24) d;
  perform ai_compute_insights();
  v := ai_get_insights();
  perform pg_temp.ok(jsonb_array_length(v) = 1, 'bodyweight trend insight computed');
  perform ai_dismiss_insight((v->0->>'id')::uuid);
  perform ai_compute_insights();
  perform pg_temp.ok(jsonb_array_length(ai_get_insights()) = 0, 'dismissed insight stays dismissed after recompute');
  -- a different finding still shows
  insert into metrics (area_id, name, value, unit, recorded_at)
  select v_area, 'resting_hr', 60, 'bpm', now() - make_interval(days => d) from generate_series(1, 3) d
  union all
  select v_area, 'resting_hr', 66, 'bpm', now() - make_interval(days => d) from generate_series(22, 24) d;
  perform ai_compute_insights();
  perform pg_temp.ok(jsonb_array_length(ai_get_insights()) = 1, 'other insights still surface');
end $$;

-- 4. Expenses land in a finance area even when a non-finance area is already called "Money".
do $$
declare v jsonb;
begin
  perform ai_create_area('Money', 'custom');
  perform ai_log_expense(12.5, 'food');
  v := ai_budget_status();
  perform pg_temp.ok((v->>'spent')::numeric = 12.5, 'expense shows up in budget status (got ' || coalesce(v->>'spent', 'null') || ', ' || coalesce(v->>'note', '') || ')');
  perform pg_temp.ok((select kind from areas where lower(name) = 'money') = 'custom', 'existing Money area left alone');
  perform ai_log_expense(7.5, 'food');
  perform pg_temp.ok((select count(*) from areas where kind = 'finance') = 1, 'only one finance area created');
  perform pg_temp.ok((ai_budget_status()->>'spent')::numeric = 20, 'second expense in same finance area');
end $$;

-- 5. log_contact dates the note in the user's timezone.
do $$
declare v jsonb; tz text;
begin
  perform ai_add_person(jsonb_build_object('name', 'Ana'));
  foreach tz in array array['Etc/GMT-14', 'Etc/GMT+12'] loop
    update user_settings set timezone = tz;
    v := ai_log_contact('Ana', 'called');
    perform pg_temp.ok(v->'person'->>'notes' like '%' || to_char(now() at time zone tz, 'YYYY-MM-DD') || ': called',
      'contact note dated in ' || tz || ' (got ' || (v->'person'->>'notes') || ')');
  end loop;
end $$;

-- 6. Weekly review: items due later than now are not "missed".
update user_settings set timezone = 'Europe/Berlin';
do $$
declare v jsonb; v_monday date; v_area uuid;
begin
  v_area := (ai_create_area('Chores', 'tasks')->'area'->>'id')::uuid;
  v_monday := (now() at time zone 'Europe/Berlin')::date - (extract(isodow from (now() at time zone 'Europe/Berlin')::date)::int - 1) + 7;
  perform ai_upsert_item(jsonb_build_object('area', 'Chores', 'title', 'Future task', 'due', ((v_monday + 2)::timestamp + interval '10 hours') at time zone 'Europe/Berlin'));
  perform ai_upsert_item(jsonb_build_object('area', 'Chores', 'title', 'Past task', 'due', now() - interval '3 days'));
  v := ai_weekly_review(v_monday);
  perform pg_temp.ok((select a->'missed' from jsonb_array_elements(v->'areas') a where a->>'area' = 'Chores') = '[]', 'future item not reported as missed next week');
  v := ai_weekly_review((now() - interval '3 days')::date - (extract(isodow from (now() - interval '3 days')::date)::int - 1));
  perform pg_temp.ok((select a->'missed' from jsonb_array_elements(v->'areas') a where a->>'area' = 'Chores') = '["Past task"]', 'past-due open item still reported as missed');
end $$;

-- 7. A reminder pending deletion can't be revived by complete/update.
do $$
declare v_id uuid; v_err text;
begin
  v_id := (ai_create_reminder(jsonb_build_object('title', 'Old', 'remind_at', '2027-01-01T09:00:00Z'))->'reminder'->>'id')::uuid;
  update reminders set apple_reminder_id = 'ek-1', sync_status = 'synced' where id = v_id;
  perform ai_delete_reminder(v_id);
  begin perform ai_complete_reminder(v_id); exception when others then v_err := sqlerrm; end;
  perform pg_temp.ok(v_err like 'reminder_not_found%', 'complete on pending_delete reminder is refused');
  v_err := null;
  begin perform ai_update_reminder(jsonb_build_object('id', v_id, 'title', 'Revived')); exception when others then v_err := sqlerrm; end;
  perform pg_temp.ok(v_err like 'reminder_not_found%', 'update on pending_delete reminder is refused');
  perform pg_temp.ok((select sync_status from reminders where id = v_id) = 'pending_delete', 'still pending_delete');
end $$;

-- 8. get_context reports negative half-hour offsets correctly.
do $$
begin
  update user_settings set timezone = 'America/St_Johns';
  perform pg_temp.ok(ai_get_context()->>'utc_offset' = '-03:30', 'St Johns offset is -03:30 (got ' || (ai_get_context()->>'utc_offset') || ')');
  update user_settings set timezone = 'Asia/Kolkata';
  perform pg_temp.ok(ai_get_context()->>'utc_offset' = '+05:30', 'Kolkata offset is +05:30');
  update user_settings set timezone = 'UTC';
  perform pg_temp.ok(ai_get_context()->>'utc_offset' = '+00:00', 'UTC offset is +00:00');
end $$;

