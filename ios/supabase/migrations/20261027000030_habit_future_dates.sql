-- Habits: ai_log_habit accepted a future date ("tomorrow"), and the streak's last_7 counted any log dated after
-- today, so a habit could show 2/7 with one real check-off. Future dates are now rejected and last_7 only counts
-- days up to today.
create or replace function public.ai_log_habit(p_item_id uuid, p_date date default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_day date := coalesce(p_date, (now() at time zone v_tz)::date);
  v_item items;
  v_log logs;
begin
  if v_day > (now() at time zone v_tz)::date then
    raise exception 'date_in_future: %', v_day;
  end if;
  select * into v_item from items where id = p_item_id;
  if v_item.id is null then
    raise exception 'item_not_found: %', p_item_id;
  end if;
  select * into v_log from logs
  where item_id = p_item_id and (logged_at at time zone v_tz)::date = v_day
  limit 1;
  if v_log.id is null then
    insert into logs (area_id, item_id, note, data, logged_at)
    values (v_item.area_id, v_item.id, null, '{"habit": true}',
            case when v_day = (now() at time zone v_tz)::date then now() else (v_day::timestamp + interval '12 hours') at time zone v_tz end)
    returning * into v_log;
  end if;
  return jsonb_build_object('action', 'logged', 'log', to_jsonb(v_log), 'streak', ai_habit_streak(p_item_id));
end;
$$;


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
      'last_7', (select count(*) from unnest(v_days) d where d > v_today - 7 and d <= v_today));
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
    'last_7', (select count(*) from unnest(v_days) d where d > v_today - 7 and d <= v_today));
end;
$$;
