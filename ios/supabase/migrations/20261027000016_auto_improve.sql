-- Auto-improve fixes (small, one per block).

-- 1. Reopening a done item left progress at 100. If status leaves 'done' and progress wasn't changed
--    in the same update, reset it to 0 (parents with milestones are recomputed by the roll-up trigger).
create or replace function public.items_reopen_progress()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if old.status = 'done' and new.status <> 'done' and new.progress = 100 and old.progress = 100 then
    new.progress := 0;
  end if;
  return new;
end;
$$;
drop trigger if exists items_reopen_progress on items;
create trigger items_reopen_progress before update of status on items
  for each row execute function public.items_reopen_progress();

-- 2. A check-in or journal entry inserted without a date got the server's (UTC) date, so an evening
--    check-in in the Americas landed on tomorrow. Default to the user's local date instead.
alter table checkins alter column date set default ((now() at time zone ai_tz())::date);
alter table journal_entries alter column date set default ((now() at time zone ai_tz())::date);
