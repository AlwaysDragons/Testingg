-- ai_delete_person existed twice (uuid from the app, text from the assistant). The Claude connector
-- refuses overloaded functions, and the text version left the person's birthday reminder behind.
-- The assistant now uses ai_remove_person(name or id), which goes through ai_delete_person(uuid).
drop function if exists public.ai_delete_person(text);

create or replace function public.ai_remove_person(p_person text)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v people := ai_find_person(p_person, false);
begin
  return ai_delete_person(v.id);
end;
$$;
grant execute on function public.ai_remove_person(text) to authenticated;
