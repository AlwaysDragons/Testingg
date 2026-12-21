-- ai_save_journal: a missing date errored (not-null violation) and blank content could wipe an AI entry.
-- No date now means today in the user's timezone (matching ai_day_digest), and blank content is rejected.
create or replace function public.ai_save_journal(p_date date, p_content text)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row journal_entries;
  v_date date := coalesce(p_date, (now() at time zone ai_tz())::date);
begin
  if nullif(trim(p_content), '') is null then
    raise exception 'content_required';
  end if;
  insert into journal_entries (date, content, source) values (v_date, p_content, 'ai')
  on conflict (user_id, date) do update set content = excluded.content
    where journal_entries.source = 'ai'
  returning * into v_row;
  if v_row.id is null then
    return jsonb_build_object('action', 'kept_manual');
  end if;
  return jsonb_build_object('action', 'saved', 'journal', to_jsonb(v_row));
end;
$$;
