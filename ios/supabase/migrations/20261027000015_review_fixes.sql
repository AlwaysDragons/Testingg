-- Review fixes for the ai_* functions (migrations 04-13). Each fix has a failing check in
-- supabase/tests/review_fixes_test.sql. Safe to re-run.

-- 1. Repeating reminders: step in the user's local time so a 09:00 reminder stays at 09:00 across DST
--    (the session runs in UTC, so timestamptz + interval moved it to 10:00 / 08:00).
create or replace function public.rrule_next(p_rule text, p_from timestamptz, p_now timestamptz, p_tz text)
returns timestamptz
language plpgsql
stable
set search_path = public
as $$
declare
  v_freq text := substring(upper(coalesce(p_rule, '')) from 'FREQ=([A-Z]+)');
  v_int int := greatest(1, coalesce(substring(upper(p_rule) from 'INTERVAL=([0-9]+)')::int, 1));
  v_step interval;
  v_n int := 1;
  v_local timestamp;
  v_next timestamptz;
begin
  v_step := case v_freq
    when 'DAILY' then make_interval(days => v_int)
    when 'WEEKLY' then make_interval(weeks => v_int)
    when 'MONTHLY' then make_interval(months => v_int)
    when 'YEARLY' then make_interval(years => v_int)
  end;
  if v_step is null or p_from is null then
    return null;
  end if;
  v_local := p_from at time zone coalesce(p_tz, 'UTC');
  -- Multiply from the original date so month ends don't drift (Jan 31 -> Feb 28 -> Mar 31).
  v_next := (v_local + v_step) at time zone coalesce(p_tz, 'UTC');
  while v_next <= p_now and v_n < 5000 loop
    v_n := v_n + 1;
    v_next := (v_local + v_step * v_n) at time zone coalesce(p_tz, 'UTC');
  end loop;
  return v_next;
end;
$$;

-- Latest definition: 12_polish.sql. Uses the timezone-aware rrule_next; a reminder pending deletion
-- can't be completed (that set it back to pending_push and revived it in Apple Reminders).
create or replace function public.ai_complete_reminder(p_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row reminders;
  v_next timestamptz;
begin
  select * into v_row from reminders where id = p_id and sync_status <> 'pending_delete';
  if v_row.id is null then
    raise exception 'reminder_not_found: %', p_id;
  end if;
  v_next := rrule_next(v_row.repeat_rule, v_row.remind_at, now(), ai_tz());
  if v_next is not null and v_row.completed_at is null then
    update reminders set remind_at = v_next, sync_status = 'pending_push', source_modified_at = now()
    where id = p_id returning * into v_row;
    return jsonb_build_object('action', 'advanced', 'next', v_next, 'reminder', to_jsonb(v_row));
  end if;
  update reminders set completed_at = coalesce(completed_at, now()), sync_status = 'pending_push', source_modified_at = now()
  where id = p_id
  returning * into v_row;
  return jsonb_build_object('action', 'completed', 'reminder', to_jsonb(v_row));
end;
$$;

-- Latest definition: 04_ai_tools.sql. Same pending_delete guard as above.
create or replace function public.ai_update_reminder(p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row reminders;
begin
  update reminders set
    title       = coalesce(trim(p->>'title'), title),
    notes       = case when p ? 'notes' then p->>'notes' else notes end,
    remind_at   = case when p ? 'remind_at' then (p->>'remind_at')::timestamptz else remind_at end,
    repeat_rule = case when p ? 'repeat' then p->>'repeat' else repeat_rule end,
    area_id     = case when p ? 'area' then (case when p->>'area' is null then null else ai_area_id(p->>'area') end) else area_id end,
    notify_mode = coalesce(p->>'notify_mode', notify_mode),
    sync_status = 'pending_push',
    source_modified_at = now()
  where id = (p->>'id')::uuid and sync_status <> 'pending_delete'
  returning * into v_row;
  if v_row.id is null then
    raise exception 'reminder_not_found: %', p->>'id';
  end if;
  return jsonb_build_object('action', 'updated', 'reminder', to_jsonb(v_row));
end;
$$;

-- 2. Latest definition: 09_money.sql. Multiply from the original date: stepping one month at a time
--    drifted month-end renewals (Jan 31 -> Feb 28 -> Mar 28 ...) and Feb 29 yearly ones.
create or replace function public.next_renewal(p_from date, p_cycle text, p_today date)
returns date
language plpgsql
immutable
as $$
declare
  v date := p_from;
  v_n int := 0;
  v_step interval := case p_cycle when 'weekly' then interval '1 week' when 'quarterly' then interval '3 months'
                                  when 'yearly' then interval '1 year' else interval '1 month' end;
begin
  if v is null then return null; end if;
  while v < p_today loop
    v_n := v_n + 1;
    v := (p_from + v_step * v_n)::date;
  end loop;
  return v;
end;
$$;

-- 3. Latest definition: 10_insights_search.sql. Dismissed insights were kept "so they don't come back",
--    but nothing checked them, so the same finding was re-added on every recompute.
create or replace function public.ai_compute_insights()
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_added int := 0;
  r record;
begin
  -- Fresh run: drop earlier undismissed computed insights (dismissed ones are kept so they don't come back).
  delete from insights where not dismissed and kind in ('correlation', 'trend');

  -- 1. Sleep the night before workout days vs other days (last 90 days).
  select
    round(avg(s.value) filter (where w.day is not null)::numeric, 1) as with_w,
    round(avg(s.value) filter (where w.day is null)::numeric, 1) as without_w,
    count(*) filter (where w.day is not null) as n_w,
    count(*) filter (where w.day is null) as n_o
  into r
  from (select (recorded_at at time zone v_tz)::date as day, value from metrics
        where name = 'sleep_hours' and recorded_at > now() - interval '90 days') s
  left join (select distinct (started_at at time zone v_tz)::date as day from workouts) w on w.day = s.day;
  if r.n_w >= 7 and r.n_o >= 7 and abs(r.with_w - r.without_w) >= 0.3 then
    insert into insights (text, kind, sample_size)
    select format('You sleep %s h before workout days vs %s h otherwise.', r.with_w, r.without_w), 'correlation', r.n_w + r.n_o
    where not exists (select 1 from insights d where d.dismissed and d.text like 'You sleep % h before workout days vs %');
    if found then v_added := v_added + 1; end if;
  end if;

  -- 2. Mood on workout days vs rest days (check-ins, last 90 days).
  select
    round(avg(c.mood) filter (where w.day is not null)::numeric, 1) as with_w,
    round(avg(c.mood) filter (where w.day is null)::numeric, 1) as without_w,
    count(*) filter (where w.day is not null) as n_w,
    count(*) filter (where w.day is null) as n_o
  into r
  from (select date as day, avg(mood) as mood from checkins where mood is not null and date > current_date - 90 group by date) c
  left join (select distinct (started_at at time zone v_tz)::date as day from workouts) w on w.day = c.day;
  if r.n_w >= 5 and r.n_o >= 5 and abs(r.with_w - r.without_w) >= 0.5 then
    insert into insights (text, kind, sample_size)
    select format('Your mood averages %s on workout days and %s on rest days.', r.with_w, r.without_w), 'correlation', r.n_w + r.n_o
    where not exists (select 1 from insights d where d.dismissed and d.text like 'Your mood averages % on workout days and % on rest days.');
    if found then v_added := v_added + 1; end if;
  end if;

  -- 3. Trends over 4 weeks for bodyweight and sleep (first vs last week averages).
  for r in
    select name, unit, count(*) n,
           round(avg(value) filter (where recorded_at > now() - interval '7 days')::numeric, 1) as recent,
           round(avg(value) filter (where recorded_at <= now() - interval '21 days')::numeric, 1) as earlier,
           count(*) filter (where recorded_at > now() - interval '7 days') as n_recent,
           count(*) filter (where recorded_at <= now() - interval '21 days') as n_earlier
    from metrics where name in ('bodyweight', 'sleep_hours', 'resting_hr') and recorded_at > now() - interval '28 days'
    group by name, unit
  loop
    if r.n_recent >= 3 and r.n_earlier >= 3 and r.recent is not null and r.earlier is not null
       and abs(r.recent - r.earlier) >= (case r.name when 'bodyweight' then 0.5 when 'sleep_hours' then 0.4 else 2 end) then
      -- Same metric and direction as a dismissed trend: keep it dismissed.
      insert into insights (text, kind, sample_size)
      select format('%s is %s %s%s over 4 weeks (%s to %s).',
                    initcap(replace(r.name, '_', ' ')), case when r.recent > r.earlier then 'up' else 'down' end,
                    abs(r.recent - r.earlier), coalesce(' ' || r.unit, ''), r.earlier, r.recent), 'trend', r.n
      where not exists (
        select 1 from insights d where d.dismissed and d.kind = 'trend'
          and d.text like initcap(replace(r.name, '_', ' ')) || ' is ' || case when r.recent > r.earlier then 'up' else 'down' end || ' % over 4 weeks %');
      if found then v_added := v_added + 1; end if;
    end if;
  end loop;

  return jsonb_build_object('added', v_added);
end;
$$;

-- 4. Latest definition: 09_money.sql. When an area named "Money" already existed with another kind,
--    ai_create_area returned it, expenses went there, and get_budget_status (which looks for kind
--    'finance') never saw them. Now a finance area is always found or created.
create or replace function public.ai_finance_area()
returns uuid
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_id uuid;
  v_area jsonb;
  v_name text;
begin
  select id into v_id from areas where kind = 'finance' order by sort_order, created_at limit 1;
  if v_id is not null then
    return v_id;
  end if;
  foreach v_name in array array['Money', 'Finance', 'Budget'] loop
    v_area := ai_create_area(v_name, 'finance', 'creditcard', '#F2A93B')->'area';
    if v_area->>'kind' = 'finance' then
      return (v_area->>'id')::uuid;
    end if;
  end loop;
  raise exception 'finance_area_not_found' using hint = 'Create an area of kind finance.';
end;
$$;

-- 5. Latest definition: 11_life_admin.sql. The note was dated in UTC, not the user's timezone.
create or replace function public.ai_log_contact(p_person text, p_note text default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row people;
begin
  update people set last_contacted = now(),
    notes = case when p_note is null then notes else concat_ws(E'\n', notes, to_char(now() at time zone ai_tz(), 'YYYY-MM-DD') || ': ' || p_note) end
  where id::text = p_person or lower(name) = lower(trim(p_person))
  returning * into v_row;
  if v_row.id is null then raise exception 'person_not_found: %', p_person; end if;
  return jsonb_build_object('action', 'logged', 'person', to_jsonb(v_row));
end;
$$;

-- 6. Latest definition: 06_checkins_review_journal.sql. "missed" listed open items due later this
--    week (or in a future week) that weren't due yet.
create or replace function public.ai_weekly_review(p_week_start date default null)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_today date := (now() at time zone v_tz)::date;
  v_week date := coalesce(p_week_start, v_today - ((extract(isodow from v_today)::int) - 1));
  v_from timestamptz := v_week::timestamp at time zone v_tz;
  v_to timestamptz := (v_week + 7)::timestamp at time zone v_tz;
begin
  return jsonb_build_object(
    'week_start', v_week,
    'week_end', v_week + 6,
    'areas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'area', a.name,
        'kind', a.kind,
        'completed', (select coalesce(jsonb_agg(i.title), '[]') from items i
                      where i.area_id = a.id and i.completed_at >= v_from and i.completed_at < v_to),
        'missed', (select coalesce(jsonb_agg(i.title), '[]') from items i
                   where i.area_id = a.id and i.status <> 'done' and i.due_date >= v_from and i.due_date < least(v_to, now())),
        'logs', (select count(*) from logs l where l.area_id = a.id and l.logged_at >= v_from and l.logged_at < v_to),
        'metrics', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'count', m.n, 'avg', m.avg, 'min', m.min, 'max', m.max, 'sum', m.sum, 'unit', m.unit)), '[]')
                    from (select name, count(*) n, round(avg(value)::numeric, 2) avg, min(value) min, max(value) max,
                                 round(sum(value)::numeric, 2) sum, max(unit) unit
                          from metrics where area_id = a.id and recorded_at >= v_from and recorded_at < v_to
                          group by name) m),
        'habits', (select coalesce(jsonb_agg(jsonb_build_object('habit', i.title,
                      'days_done', (select count(distinct (l.logged_at at time zone v_tz)::date) from logs l
                                    where l.item_id = i.id and l.logged_at >= v_from and l.logged_at < v_to))), '[]')
                   from items i where i.area_id = a.id and i.recurrence is not null and i.status <> 'done')
      ) order by a.sort_order)
      from areas a where not a.hidden), '[]'),
    'workouts', (select count(*) from workouts w where w.started_at >= v_from and w.started_at < v_to),
    'checkins', (select jsonb_build_object('count', count(*), 'avg_mood', round(avg(mood)::numeric, 1), 'avg_energy', round(avg(energy)::numeric, 1))
                 from checkins c where c.date >= v_week and c.date < v_week + 7)
  );
end;
$$;

-- 7. Latest definition: 13_claude_connector.sql. to_char on a negative interval printed half-hour
--    offsets as "-03:-30" (Newfoundland), and positive offsets had no sign.
create or replace function public.ai_get_context()
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_mode text;
  v_min int;
begin
  select default_notify_mode into v_mode from user_settings where user_id = auth.uid();
  v_min := round(extract(epoch from (now() at time zone v_tz) - (now() at time zone 'UTC')) / 60)::int;
  return jsonb_build_object(
    'now_utc', now(),
    'timezone', v_tz,
    'local_time', to_char(now() at time zone v_tz, 'YYYY-MM-DD"T"HH24:MI:SS'),
    'weekday', trim(to_char(now() at time zone v_tz, 'Day')),
    'utc_offset', case when v_min < 0 then '-' else '+' end
                  || lpad((abs(v_min) / 60)::text, 2, '0') || ':' || lpad((abs(v_min) % 60)::text, 2, '0'),
    'default_notify_mode', coalesce(v_mode, 'app'));
end;
$$;

-- Same grants as the originals (create or replace keeps existing privileges; the new overload needs its own).
revoke all on function public.rrule_next(text, timestamptz, timestamptz, text) from public, anon;
grant execute on function public.rrule_next(text, timestamptz, timestamptz, text) to authenticated;
