-- Quick capture can now log hangouts and save memories; undo removes those too.
-- Same function as 20261027000005 plus the interactions / people / memories branches.
create or replace function public.ai_undo_capture(p_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_cap captures;
  v_entry jsonb;
  v_table text;
  v_row uuid;
  v_undone integer := 0;
begin
  select * into v_cap from captures where id = p_id;
  if v_cap.id is null then
    raise exception 'capture_not_found: %', p_id;
  end if;

  for v_entry in select * from jsonb_array_elements(coalesce(v_cap.data->'created', '[]'))
  loop
    v_table := v_entry->>'table';
    v_row := (v_entry->>'id')::uuid;
    if v_table = 'items' then
      delete from items where id = v_row;
    elsif v_table = 'logs' then
      delete from logs where id = v_row;
    elsif v_table = 'metrics' then
      delete from metrics where id = v_row;
    elsif v_table = 'reminders' then
      update reminders set sync_status = 'pending_delete', source_modified_at = now()
      where id = v_row and apple_reminder_id is not null;
      delete from reminders where id = v_row and apple_reminder_id is null;
    elsif v_table = 'interactions' then
      delete from interactions where id = v_row;
    elsif v_table = 'people' then
      -- Only remove a person the capture created if they have no other hangouts.
      delete from people p where p.id = v_row
        and not exists (select 1 from interactions i where i.person_id = p.id);
    elsif v_table = 'memories' then
      delete from memories where id = v_row;
    elsif v_table = 'areas' then
      -- Only remove an area routing created if nothing else was added to it since.
      delete from areas a where a.id = v_row
        and not exists (select 1 from items i where i.area_id = a.id)
        and not exists (select 1 from logs l where l.area_id = a.id)
        and not exists (select 1 from metrics m where m.area_id = a.id);
    else
      continue;
    end if;
    v_undone := v_undone + 1;
  end loop;

  update captures
  set status = 'inbox', routed_area_id = null, routed_item_id = null,
      data = (data - 'created') || jsonb_build_object('undone_at', now())
  where id = p_id;

  return jsonb_build_object('action', 'undone', 'undone', v_undone);
end;
$$;

grant execute on function public.ai_undo_capture(uuid) to authenticated;
