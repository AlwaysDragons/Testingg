-- Live updates for tables the assistant now edits: settings, journal, friends and hangouts.
-- (Without these, a change made in chat or by the Claude connector only showed after a manual refresh.)
do $$
declare t text;
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then return; end if;
  foreach t in array array['user_settings', 'journal_entries', 'people', 'interactions'] loop
    if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end;
$$;
