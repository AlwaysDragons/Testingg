-- Phase 21: let the assistant change (not just add) what's already stored: areas and their settings
-- (gym weekly target, nutrition targets, budgets), friend interactions, people, metrics and logs.
-- Additive only: new functions, no table changes. All security invoker, so RLS keeps rows per user.

-- Rename / restyle / pin / hide an area, and merge settings into config.
-- A config key set to null is removed. 'locked' (Face ID) can never be changed from chat.
create or replace function public.ai_update_area(p_area text, p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_id uuid := ai_area_id(p_area);
  v_row areas;
  v_cfg jsonb := coalesce(p->'config', '{}'::jsonb) - 'locked';
  v_name text := nullif(btrim(p->>'name'), '');
  v_color text := nullif(btrim(p->>'color'), '');
  v_new jsonb;
  k text;
  v jsonb;
begin
  if jsonb_typeof(v_cfg) <> 'object' then raise exception 'config_must_be_object'; end if;
  if v_color is not null and v_color !~ '^#[0-9A-Fa-f]{6}$' then raise exception 'color_must_be_hex: use #RRGGBB'; end if;
  if v_name is not null and exists (select 1 from areas where lower(name) = lower(v_name) and id <> v_id) then
    raise exception 'area_name_taken: %', v_name;
  end if;
  -- Merge config: null removes a key; an object merges into an existing object one level deep
  -- (so {"targets": {"protein_g": 180}} keeps the water and calorie targets).
  select config into v_new from areas where id = v_id;
  for k, v in select * from jsonb_each(v_cfg) loop
    if v = 'null'::jsonb then
      v_new := v_new - k;
    elsif jsonb_typeof(v) = 'object' and jsonb_typeof(v_new->k) = 'object' then
      v_new := jsonb_set(v_new, array[k], jsonb_strip_nulls((v_new->k) || v));
    else
      v_new := jsonb_set(v_new, array[k], v);
    end if;
  end loop;
  update areas set
    name = coalesce(v_name, name),
    icon = case when p ? 'icon' then nullif(btrim(p->>'icon'), '') else icon end,
    color = coalesce(v_color, color),
    pinned = coalesce((p->>'pinned')::boolean, pinned),
    hidden = coalesce((p->>'hidden')::boolean, hidden),
    config = v_new
  where id = v_id
  returning * into v_row;
  return jsonb_build_object('action', 'updated', 'area', to_jsonb(v_row) - 'user_id');
end;
$$;

-- Fix a logged hangout/call/text (wrong day, note or kind). last_contacted follows via the existing trigger.
create or replace function public.ai_update_interaction(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row interactions;
begin
  if (p->>'happened_at')::timestamptz > now() + interval '1 day' then raise exception 'happened_at_in_future'; end if;
  update interactions set
    kind = coalesce(nullif(p->>'kind', ''), kind),
    note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
    happened_at = coalesce((p->>'happened_at')::timestamptz, happened_at)
  where id = p_id
  returning * into v_row;
  if v_row.id is null then raise exception 'interaction_not_found'; end if;
  return jsonb_build_object('action', 'updated', 'interaction', to_jsonb(v_row) - 'user_id');
end;
$$;

create or replace function public.ai_delete_interaction(p_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
begin
  delete from interactions where id = p_id;
  if not found then raise exception 'interaction_not_found'; end if;
  return jsonb_build_object('action', 'deleted');
end;
$$;

-- Remove a person (and their interaction history, by cascade). Only on a clear request.
create or replace function public.ai_delete_person(p_person text)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v people := ai_find_person(p_person, false);
begin
  delete from people where id = v.id;
  return jsonb_build_object('action', 'deleted', 'name', v.name);
end;
$$;

-- The metric a correction targets: newest with that name, optionally in one area and/or on one local day.
create or replace function public.ai_find_metric(p_name text, p_area text default null, p_date date default null)
returns metrics
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v metrics;
  v_area uuid := case when p_area is null then null else ai_area_id(p_area) end;
begin
  select * into v from metrics
  where lower(name) = lower(btrim(p_name))
    and (v_area is null or area_id = v_area)
    and (p_date is null or (recorded_at at time zone ai_tz())::date = p_date)
  order by recorded_at desc
  limit 1;
  if v.id is null then raise exception 'metric_not_found: %', p_name; end if;
  return v;
end;
$$;

-- "My weight yesterday was 80, not 85": change the value (and unit) of that entry.
create or replace function public.ai_correct_metric(p_name text, p_value double precision, p_unit text default null,
                                                    p_area text default null, p_date date default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v metrics := ai_find_metric(p_name, p_area, p_date);
begin
  update metrics set value = p_value, unit = coalesce(nullif(btrim(p_unit), ''), unit)
  where id = v.id returning * into v;
  return jsonb_build_object('action', 'corrected', 'metric', to_jsonb(v) - 'user_id', 'synced_source', v.source not in ('manual', 'ai'));
end;
$$;

create or replace function public.ai_delete_metric(p_name text, p_area text default null, p_date date default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v metrics := ai_find_metric(p_name, p_area, p_date);
begin
  delete from metrics where id = v.id;
  return jsonb_build_object('action', 'deleted', 'metric', jsonb_build_object('name', v.name, 'value', v.value, 'recorded_at', v.recorded_at));
end;
$$;

-- Edit or delete a log entry by id (ids come from query_area / get_day_digest).
create or replace function public.ai_update_log(p_id uuid, p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v logs;
begin
  update logs set
    note = case when p ? 'note' then nullif(btrim(p->>'note'), '') else note end,
    logged_at = coalesce((p->>'logged_at')::timestamptz, logged_at)
  where id = p_id returning * into v;
  if v.id is null then raise exception 'log_not_found'; end if;
  return jsonb_build_object('action', 'updated', 'log', to_jsonb(v) - 'user_id');
end;
$$;

create or replace function public.ai_delete_log(p_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
begin
  delete from logs where id = p_id;
  if not found then raise exception 'log_not_found'; end if;
  return jsonb_build_object('action', 'deleted');
end;
$$;

grant execute on function public.ai_update_area(text, jsonb) to authenticated;
grant execute on function public.ai_update_interaction(uuid, jsonb) to authenticated;
grant execute on function public.ai_delete_interaction(uuid) to authenticated;
grant execute on function public.ai_delete_person(text) to authenticated;
grant execute on function public.ai_find_metric(text, text, date) to authenticated;
grant execute on function public.ai_correct_metric(text, double precision, text, text, date) to authenticated;
grant execute on function public.ai_delete_metric(text, text, date) to authenticated;
grant execute on function public.ai_update_log(uuid, jsonb) to authenticated;
grant execute on function public.ai_delete_log(uuid) to authenticated;
