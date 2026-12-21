-- ai_log_measurement: the app calls this directly (no schema check), and it stored blank types and zero, negative,
-- NaN or infinite values that then skewed the measurement charts. Type is now required and the value must be a
-- positive finite number. (NaN sorts above Infinity in Postgres, so "< 'Infinity'" excludes both.)
create or replace function public.ai_log_measurement(p_type text, p_value double precision, p_unit text, p_recorded_at timestamptz default null, p_photo_path text default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row body_measurements;
begin
  if nullif(trim(p_type), '') is null then
    raise exception 'type_required';
  end if;
  if p_value is null or not (p_value > 0 and p_value < 'Infinity'::float8) then
    raise exception 'value_must_be_positive';
  end if;
  if p_photo_path is not null and split_part(p_photo_path, '/', 1) <> auth.uid()::text then
    raise exception 'photo_path_must_be_in_your_folder';
  end if;
  insert into body_measurements (type, value, unit, recorded_at, photo_path)
  values (lower(trim(p_type)), p_value, p_unit, coalesce(p_recorded_at, now()), p_photo_path)
  returning * into v_row;
  return jsonb_build_object('action', 'recorded', 'measurement', to_jsonb(v_row));
end;
$$;
