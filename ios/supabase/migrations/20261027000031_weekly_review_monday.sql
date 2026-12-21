-- ai_weekly_review: a week_start that wasn't a Monday (the model passing "2026-12-23" for "this week") produced a
-- Wednesday-to-Tuesday "week" that mixed two weeks of data. The given date now snaps to its week's Monday.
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
  v_base date := coalesce(p_week_start, v_today);
  v_week date := v_base - ((extract(isodow from v_base)::int) - 1);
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
