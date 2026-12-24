-- query_area: each Hevy workout also returns its hevy_id, so the assistant can propose a change to a specific workout
-- (hevy_update_workout; the phone applies it after the user taps Confirm). Same function as in 20261027000004
-- otherwise; `create or replace` keeps its grants. Purely additive: one more key per workout.

create or replace function public.ai_query_area(
  p_area text,
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_status text default null,
  p_tag text default null,
  p_limit integer default 50
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_area areas;
  v_from timestamptz := coalesce(p_from, now() - interval '30 days');
  v_to timestamptz := coalesce(p_to, now());
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_result jsonb;
begin
  select * into v_area from areas where id = ai_area_id(p_area);

  v_result := jsonb_build_object(
    'area', jsonb_build_object('id', v_area.id, 'name', v_area.name, 'kind', v_area.kind),
    'range', jsonb_build_object('from', v_from, 'to', v_to),
    'items', coalesce((
      select jsonb_agg(to_jsonb(i) - 'user_id' - 'created_at' order by i.status = 'done', i.due_date nulls last, i.priority desc)
      from (
        select * from items
        where area_id = v_area.id
          and (p_status is null or status = p_status)
          and (p_tag is null or p_tag = any (tags))
          and (p_from is null and p_to is null
               or coalesce(due_date, completed_at, updated_at) between v_from and v_to)
        order by status = 'done', due_date nulls last
        limit v_limit
      ) i), '[]'),
    'logs', coalesce((
      select jsonb_agg(jsonb_build_object('id', l.id, 'item_id', l.item_id, 'note', l.note, 'data', l.data, 'logged_at', l.logged_at) order by l.logged_at desc)
      from (
        select * from logs where area_id = v_area.id and logged_at between v_from and v_to
        order by logged_at desc limit v_limit
      ) l), '[]'),
    'metrics', coalesce((
      select jsonb_agg(jsonb_build_object('name', m.name, 'value', m.value, 'unit', m.unit, 'recorded_at', m.recorded_at) order by m.recorded_at desc)
      from (
        select * from metrics where area_id = v_area.id and recorded_at between v_from and v_to
        order by recorded_at desc limit v_limit
      ) m), '[]')
  );

  if v_area.kind = 'gym' then
    v_result := v_result || jsonb_build_object('workouts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', w.id, 'hevy_id', w.hevy_id, 'title', w.title, 'started_at', w.started_at, 'ended_at', w.ended_at,
        'exercises', (
          select coalesce(jsonb_agg(e order by (e->>'index')::int), '[]')
          from (
            select jsonb_build_object(
              'index', s.exercise_index,
              'exercise', s.exercise_title,
              'sets', count(*) filter (where coalesce(s.set_type, 'normal') <> 'warmup'),
              'top_weight_kg', max(s.weight_kg),
              'max_reps', max(s.reps),
              'volume_kg', round(sum(coalesce(s.weight_kg, 0) * coalesce(s.reps, 0)) filter (where coalesce(s.set_type, 'normal') <> 'warmup')::numeric, 1)
            ) as e
            from workout_sets s
            where s.workout_id = w.id
            group by s.exercise_index, s.exercise_title
          ) x)
      ) order by w.started_at desc)
      from (
        select * from workouts where started_at between v_from and v_to
        order by started_at desc limit v_limit
      ) w), '[]'));
  end if;

  return v_result;
end;
$$;
