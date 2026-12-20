-- Starting a focus session ends any open one. If that one already ran past its planned length
-- (left running, or started from chat and forgotten), credit the planned time, not up to 2x.
create or replace function public.ai_start_focus(p_area text, p_minutes int default 25)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row logs;
  v_open logs;
begin
  select * into v_open from logs
  where data->>'focus' = 'true' and not (data ? 'ended_at')
  order by logged_at desc limit 1;
  if v_open.id is not null then
    perform ai_end_focus_at(least(now(), (v_open.data->>'started_at')::timestamptz
                                         + make_interval(mins => coalesce((v_open.data->>'planned_minutes')::int, 25))));
  end if;
  insert into logs (area_id, note, data)
  values (ai_area_id(p_area), 'Focus session',
          jsonb_build_object('focus', true, 'started_at', now(), 'planned_minutes', greatest(1, least(coalesce(p_minutes, 25), 240))))
  returning * into v_row;
  return jsonb_build_object('action', 'started', 'log', to_jsonb(v_row));
end;
$$;
grant execute on function public.ai_start_focus(text, int) to authenticated;
