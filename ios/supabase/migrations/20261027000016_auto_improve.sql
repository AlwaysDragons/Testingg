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

-- 3. A subscription renewing today or tomorrow got a renewal reminder dated in the past
--    (2 days before at 09:00). Remind a few minutes from now instead; skip renewals already passed.
create or replace function public.sync_subscription_reminder(p_id uuid)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_sub subscriptions;
  v_tz text := ai_tz();
  v_at timestamptz;
  v_rem uuid;
begin
  select * into v_sub from subscriptions where id = p_id;
  if v_sub.id is null or v_sub.renews_on is null then return; end if;
  -- Renewal already passed: no reminder. Renewing today/tomorrow: remind soon rather than in the past.
  if v_sub.renews_on < (now() at time zone v_tz)::date then return; end if;
  v_at := greatest(((v_sub.renews_on - 2)::timestamp + interval '9 hours') at time zone v_tz,
                   date_trunc('minute', now()) + interval '5 minutes');
  select id into v_rem from reminders where id = v_sub.reminder_id;
  if v_rem is null then
    v_rem := (ai_create_reminder(jsonb_build_object(
      'title', v_sub.name || ' renews on ' || to_char(v_sub.renews_on, 'Mon DD'),
      'remind_at', v_at, 'notes', v_sub.amount || ' ' || v_sub.currency || ' ' || v_sub.billing_cycle,
      'area', v_sub.area_id::text))->'reminder'->>'id')::uuid;
    update subscriptions set reminder_id = v_rem where id = p_id;
  else
    update reminders set title = v_sub.name || ' renews on ' || to_char(v_sub.renews_on, 'Mon DD'), remind_at = v_at,
      completed_at = null, sync_status = 'pending_push', source_modified_at = now()
    where id = v_rem and (remind_at is distinct from v_at or completed_at is not null);
  end if;
end;
$$;
