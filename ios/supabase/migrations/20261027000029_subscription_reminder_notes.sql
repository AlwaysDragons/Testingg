-- sync_subscription_reminder: changing a subscription's amount, currency or billing cycle left its renewal
-- reminder saying the old price ("10.00 USD monthly"), because the reminder was only touched when its time moved.
-- Now the title and notes are refreshed too whenever they differ.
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
  v_title text;
  v_notes text;
begin
  select * into v_sub from subscriptions where id = p_id;
  if v_sub.id is null or v_sub.renews_on is null then return; end if;
  -- Renewal already passed: no reminder. Renewing today/tomorrow: remind soon rather than in the past.
  if v_sub.renews_on < (now() at time zone v_tz)::date then return; end if;
  v_at := greatest(((v_sub.renews_on - 2)::timestamp + interval '9 hours') at time zone v_tz,
                   date_trunc('minute', now()) + interval '5 minutes');
  v_title := v_sub.name || ' renews on ' || to_char(v_sub.renews_on, 'Mon DD');
  v_notes := v_sub.amount || ' ' || v_sub.currency || ' ' || v_sub.billing_cycle;
  select id into v_rem from reminders where id = v_sub.reminder_id;
  if v_rem is null then
    v_rem := (ai_create_reminder(jsonb_build_object(
      'title', v_title, 'remind_at', v_at, 'notes', v_notes,
      'area', v_sub.area_id::text))->'reminder'->>'id')::uuid;
    update subscriptions set reminder_id = v_rem where id = p_id;
  else
    update reminders set title = v_title, notes = v_notes, remind_at = v_at,
      completed_at = null, sync_status = 'pending_push', source_modified_at = now()
    where id = v_rem and (remind_at is distinct from v_at or completed_at is not null
                          or title is distinct from v_title or notes is distinct from v_notes);
  end if;
end;
$$;
