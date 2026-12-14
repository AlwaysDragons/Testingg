-- Auto-improve fixes (small, one per block).

-- 1. Reopening a done item left progress at 100. If status leaves 'done' and progress wasn't changed
--    in the same update, reset it to 0 (parents with milestones are recomputed by the roll-up trigger).
create or replace function public.items_reopen_progress()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.status = 'done' and new.status <> 'done' and new.progress = 100 and old.progress = 100 then
    new.progress := 0;
  end if;
  return new;
end;
$$;
drop trigger if exists items_reopen_progress on items;
create trigger items_reopen_progress before update of status on items
  for each row execute function public.items_reopen_progress();

-- 2. A check-in or journal entry inserted without a date got the server's (UTC) date, so an evening
--    check-in in the Americas landed on tomorrow. Default to the user's local date instead.
alter table checkins alter column date set default ((now() at time zone ai_tz())::date);
alter table journal_entries alter column date set default ((now() at time zone ai_tz())::date);

-- 3. A subscription renewing today or tomorrow got a renewal reminder dated in the past
--    (2 days before at 09:00). Remind a few minutes from now instead; skip renewals already passed.
create or replace function public.sync_subscription_reminder(p_id uuid)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_sub subscriptions;
  v_tz text := ai_tz();
  v_at timestamptz;
  v_rem uuid;
begin
  select * into v_sub from subscriptions where id = p_id;
  if v_sub.id is null or v_sub.renews_on is null then return; end if;
  -- Renewal already passed: no reminder. Renewing today/tomorrow: remind soon rather than in the past.
  if v_sub.renews_on < (now() at time zone v_tz)::date then return; end if;
  v_at := greatest(((v_sub.renews_on - 2)::timestamp + interval '9 hours') at time zone v_tz,
                   date_trunc('minute', now()) + interval '5 minutes');
  select id into v_rem from reminders where id = v_sub.reminder_id;
  if v_rem is null then
    v_rem := (ai_create_reminder(jsonb_build_object(
      'title', v_sub.name || ' renews on ' || to_char(v_sub.renews_on, 'Mon DD'),
      'remind_at', v_at, 'notes', v_sub.amount || ' ' || v_sub.currency || ' ' || v_sub.billing_cycle,
      'area', v_sub.area_id::text))->'reminder'->>'id')::uuid;
    update subscriptions set reminder_id = v_rem where id = p_id;
  else
    update reminders set title = v_sub.name || ' renews on ' || to_char(v_sub.renews_on, 'Mon DD'), remind_at = v_at,
      completed_at = null, sync_status = 'pending_push', source_modified_at = now()
    where id = v_rem and (remind_at is distinct from v_at or completed_at is not null);
  end if;
end;
$$;

-- 4. Habit nudges fired after 3 days for weekly/monthly habits too, and ignored the habit's grace days.
create or replace function public.ai_nudges()
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_out jsonb := '[]';
  v_days int;
  v_n int;
  r record;
begin
  -- No weight logged in 5+ days (only if you've logged weight in the last 60 days).
  select extract(day from now() - max(recorded_at))::int into v_days from metrics
  where name = 'bodyweight' and recorded_at > now() - interval '60 days';
  if v_days >= 5 then
    v_out := v_out || jsonb_build_object('kind', 'bodyweight', 'text', format('No weight logged in %s days.', v_days));
  end if;
  -- No workout in 5+ days, if you usually train (4+ workouts in the last 30 days before that).
  select count(*) into v_n from workouts where started_at > now() - interval '35 days';
  select extract(day from now() - max(started_at))::int into v_days from workouts;
  if v_n >= 4 and v_days >= 5 then
    v_out := v_out || jsonb_build_object('kind', 'workout', 'text', format('No workout in %s days.', v_days));
  end if;
  -- Habits not done for 3+ days.
  for r in
    select i.title, coalesce(extract(day from now() - max(l.logged_at))::int, extract(day from now() - i.created_at)::int) as days
    from items i left join logs l on l.item_id = i.id
    where i.recurrence is not null and i.status <> 'done'
    group by i.id, i.title, i.created_at, i.recurrence, i.data
    -- 3 days for daily habits, a period plus 1 day for weekly/monthly ones, plus the habit's grace days.
    having coalesce(extract(day from now() - max(l.logged_at))::int, extract(day from now() - i.created_at)::int)
           >= (case when i.recurrence ilike '%FREQ=MONTHLY%' then 32 when i.recurrence ilike '%FREQ=WEEKLY%' then 8 else 3 end)
              + coalesce((i.data->>'grace')::int, 0)
    limit 3
  loop
    v_out := v_out || jsonb_build_object('kind', 'habit', 'text', format('%s: not done in %s days.', r.title, r.days));
  end loop;
  -- Pile of overdue items.
  select count(*) into v_n from items where status <> 'done' and due_date < now() - interval '1 day';
  if v_n >= 3 then
    v_out := v_out || jsonb_build_object('kind', 'overdue', 'text', format('%s items are overdue.', v_n));
  end if;
  -- People you want to stay in touch with (people.contact_every_days).
  for r in
    select name, extract(day from now() - last_contacted)::int as days from people
    where contact_every_days is not null and (last_contacted is null or last_contacted < now() - make_interval(days => contact_every_days))
    order by last_contacted nulls first limit 2
  loop
    v_out := v_out || jsonb_build_object('kind', 'person', 'text',
      case when r.days is null then format('Reach out to %s.', r.name) else format('Reach out to %s (last contact %s days ago).', r.name, r.days) end);
  end loop;
  return v_out;
end;
$$;

-- 5. Ending a focus session while offline was lost: the next launch found the open session and revived it.
--    The app now retries later with the real end time (clamped to [start, now]).
create or replace function public.ai_end_focus_at(p_ended_at timestamptz)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row logs;
  v_end timestamptz;
  v_minutes int;
begin
  select * into v_row from logs
  where data->>'focus' = 'true' and not (data ? 'ended_at')
  order by logged_at desc limit 1;
  if v_row.id is null then
    return jsonb_build_object('action', 'none');
  end if;
  v_end := least(greatest(coalesce(p_ended_at, now()), (v_row.data->>'started_at')::timestamptz), now());
  v_minutes := least(round(extract(epoch from v_end - (v_row.data->>'started_at')::timestamptz) / 60)::int,
                     (v_row.data->>'planned_minutes')::int * 2);
  update logs set data = data || jsonb_build_object('ended_at', v_end, 'minutes', greatest(v_minutes, 0)),
                  note = 'Focus ' || greatest(v_minutes, 0) || ' min'
  where id = v_row.id
  returning * into v_row;
  return jsonb_build_object('action', 'ended', 'log', to_jsonb(v_row), 'minutes', greatest(v_minutes, 0));
end;
$$;
grant execute on function public.ai_end_focus_at(timestamptz) to authenticated;

-- 6. Blank expense categories fall back to 'other' (was stored as '').
create or replace function public.ai_log_expense(p_amount numeric, p_category text, p_note text default null, p_spent_at timestamptz default null, p_currency text default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_area uuid := ai_finance_area();
  v_currency text;
  v_row metrics;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'amount_must_be_positive';
  end if;
  select coalesce(p_currency, config->>'currency', 'USD') into v_currency from areas where id = v_area;
  insert into metrics (area_id, name, value, unit, recorded_at, data, source)
  values (v_area, 'expense', p_amount, upper(v_currency), coalesce(p_spent_at, now()),
          jsonb_build_object('category', coalesce(nullif(lower(trim(p_category)), ''), 'other'), 'note', p_note), 'ai')
  returning * into v_row;
  return jsonb_build_object('action', 'recorded', 'metric', to_jsonb(v_row));
end;
$$;

-- 7. Weekly/monthly habit streaks count periods, not days; done_today means done this period.
create or replace function public.ai_habit_streak(p_item_id uuid)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_today date := (now() at time zone v_tz)::date;
  v_item items;
  v_grace int;
  v_skip int[];
  v_days date[];
  v_day date;
  v_current int := 0;
  v_longest int := 0;
  v_run int := 0;
  v_missed int := 0;
  v_counting boolean := true;
  v_first date;
  v_unit text;
  v_periods date[];
  v_p date;
begin
  select * into v_item from items where id = p_item_id;
  if v_item.id is null then return null; end if;
  v_grace := coalesce((v_item.data->>'grace')::int, 0);
  v_skip := coalesce(array(select jsonb_array_elements_text(v_item.data->'skip_days')::int), '{}');
  select coalesce(array_agg(distinct (logged_at at time zone v_tz)::date), '{}') into v_days from logs where item_id = p_item_id;
  v_first := least(coalesce((select min(d) from unnest(v_days) d), v_today), (v_item.created_at at time zone v_tz)::date);

  -- Weekly/monthly habits: count consecutive weeks/months with at least one log (the current one may still be open).
  v_unit := case when v_item.recurrence ilike '%FREQ=MONTHLY%' then 'month' when v_item.recurrence ilike '%FREQ=WEEKLY%' then 'week' end;
  if v_unit is not null then
    v_periods := coalesce(array(select distinct date_trunc(v_unit, d)::date from unnest(v_days) d), '{}');
    v_p := date_trunc(v_unit, v_today)::date;
    while v_p >= date_trunc(v_unit, v_first)::date loop
      if v_p = any (v_periods) then
        v_run := v_run + 1;
      elsif v_p <> date_trunc(v_unit, v_today)::date then
        if v_counting then v_current := v_run; v_counting := false; end if;
        v_longest := greatest(v_longest, v_run);
        v_run := 0;
      end if;
      v_p := (v_p - ('1 ' || v_unit)::interval)::date;
    end loop;
    if v_counting then v_current := v_run; end if;
    return jsonb_build_object(
      'item_id', v_item.id, 'title', v_item.title, 'current', v_current, 'longest', greatest(v_longest, v_run), 'unit', v_unit,
      'done_today', date_trunc(v_unit, v_today)::date = any (v_periods),
      'last_7', (select count(*) from unnest(v_days) d where d > v_today - 7));
  end if;

  -- Walk back from today: current streak (stops at the first break), then longest over all history.
  v_day := v_today;
  while v_day >= v_first loop
    if extract(isodow from v_day)::int = any (v_skip) then
      null;
    elsif v_day = any (v_days) then
      v_run := v_run + 1;
      v_missed := 0;
    elsif v_day = v_today then
      null;  -- today isn't over yet
    else
      v_missed := v_missed + 1;
      if v_missed > v_grace then
        if v_counting then v_current := v_run; v_counting := false; end if;
        v_longest := greatest(v_longest, v_run);
        v_run := 0;
        v_missed := 0;
      end if;
    end if;
    v_day := v_day - 1;
  end loop;
  if v_counting then v_current := v_run; end if;
  v_longest := greatest(v_longest, v_run);

  return jsonb_build_object(
    'item_id', v_item.id, 'title', v_item.title, 'current', v_current, 'longest', v_longest,
    'done_today', v_today = any (v_days),
    'last_7', (select count(*) from unnest(v_days) d where d > v_today - 7));
end;
$$;


-- 8. list_reminders is capped at 200 (open first, then latest done).
create or replace function public.ai_list_reminders(p_area text default null, p_from timestamptz default null, p_to timestamptz default null, p_include_done boolean default false)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_area uuid;
begin
  if p_area is not null then
    v_area := ai_area_id(p_area);
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', r.id, 'title', r.title, 'notes', r.notes, 'remind_at', r.remind_at, 'repeat', r.repeat_rule,
      'notify_mode', r.notify_mode, 'area_id', r.area_id, 'completed_at', r.completed_at
    ) order by r.remind_at nulls last)
    from (
      select * from reminders r
      where (v_area is null or r.area_id = v_area)
        and (p_include_done or r.completed_at is null)
        and r.sync_status <> 'pending_delete'
        and (p_from is null or r.remind_at >= p_from)
        and (p_to is null or r.remind_at < p_to)
      -- Open ones first, then the most recently done, capped so the model's context stays small.
      order by (r.completed_at is not null), r.completed_at desc nulls first, r.remind_at nulls last
      limit 200
    ) r
  ), '[]');
end;
$$;
