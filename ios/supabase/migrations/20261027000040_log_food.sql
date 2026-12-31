-- Round 9 (nutrition): ai_log_food for the Claude connector's log_food tool.
-- NOT APPLIED. Additive only (one new function, nothing dropped or changed). The in-app chat does not need it
-- (it writes the same rows straight to logs / metrics as the user); without it the connector falls back to
-- ai_record_metric + ai_log_entry. Roll back with: drop function if exists public.ai_log_food(jsonb);
--
-- Writes the same records the app's Nutrition page writes: per food one meal log (data.meal = true and the
-- estimate) and its calories / protein_g metrics (data.meal_id = the log's id), in the Nutrition area (the one
-- with targets, else the one named Nutrition; created with default targets if there is none). All or nothing.
-- Ids come from the caller, and a log id that already exists is skipped, so a retried call can't count twice.
create or replace function public.ai_log_food(p_entries jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_area uuid;
  v_e jsonb;
  v_m jsonb;
  v_log logs;
  v_metric metrics;
  v_logs jsonb := '[]';
  v_metrics jsonb := '[]';
begin
  if jsonb_typeof(p_entries) <> 'array' or jsonb_array_length(p_entries) = 0 or jsonb_array_length(p_entries) > 12 then
    raise exception 'entries_invalid';
  end if;
  select id into v_area from areas where config ? 'targets' order by sort_order limit 1;
  if v_area is null then
    select id into v_area from areas where lower(btrim(name)) = 'nutrition' limit 1;
  end if;
  if v_area is null then
    insert into areas (name, kind, icon, color, pinned, sort_order, config)
    values ('Nutrition', 'custom', 'drop', '#4FB3D9', true, (select count(*) from areas),
            jsonb_build_object('targets', jsonb_build_object('water_ml', 2500, 'protein_g', 140, 'calories', 2400), 'supplements', '[]'::jsonb))
    returning id into v_area;
  end if;

  for v_e in select * from jsonb_array_elements(p_entries) loop
    if exists (select 1 from logs where id = (v_e->'log'->>'id')::uuid) then continue; end if;
    insert into logs (id, area_id, note, data, logged_at)
    values ((v_e->'log'->>'id')::uuid, v_area, left(nullif(btrim(v_e->'log'->>'note'), ''), 200),
            coalesce(v_e->'log'->'data', '{}'::jsonb) || '{"meal": true}'::jsonb,
            coalesce((v_e->'log'->>'logged_at')::timestamptz, now()))
    returning * into v_log;
    v_logs := v_logs || jsonb_build_object('id', v_log.id, 'note', v_log.note, 'logged_at', v_log.logged_at);
    for v_m in select * from jsonb_array_elements(coalesce(v_e->'metrics', '[]'::jsonb)) loop
      if (v_m->>'name') not in ('calories', 'protein_g') or (v_m->>'value')::double precision <= 0 then continue; end if;
      insert into metrics (area_id, name, value, unit, recorded_at, data, source)
      values (v_area, v_m->>'name', (v_m->>'value')::double precision, v_m->>'unit', v_log.logged_at,
              jsonb_build_object('meal_id', v_log.id, 'estimated', true), 'ai')
      returning * into v_metric;
      v_metrics := v_metrics || jsonb_build_object('id', v_metric.id, 'name', v_metric.name, 'value', v_metric.value);
    end loop;
  end loop;
  return jsonb_build_object('action', 'food_logged', 'area_id', v_area, 'logs', v_logs, 'metrics', v_metrics);
end;
$$;

grant execute on function public.ai_log_food(jsonb) to authenticated;
