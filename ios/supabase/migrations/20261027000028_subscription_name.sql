-- ai_upsert_subscription: a blank name (or one that's only spaces) was saved as an unnamed subscription, and a
-- later blank call silently updated it. Now the name is required and a new subscription needs an amount.
create or replace function public.ai_upsert_subscription(p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row subscriptions;
  v_today date := (now() at time zone ai_tz())::date;
begin
  if nullif(trim(p->>'name'), '') is null then
    raise exception 'name_required';
  end if;
  select * into v_row from subscriptions where lower(name) = lower(trim(p->>'name')) limit 1;
  if v_row.id is null then
    if p->>'amount' is null then raise exception 'amount_required'; end if;
    insert into subscriptions (name, amount, currency, billing_cycle, renews_on, area_id, notes)
    values (trim(p->>'name'), (p->>'amount')::numeric,
            upper(coalesce(p->>'currency', (select config->>'currency' from areas where id = ai_finance_area()), 'USD')),
            coalesce(p->>'billing_cycle', 'monthly'), (p->>'renews_on')::date, ai_finance_area(), p->>'notes')
    returning * into v_row;
  else
    update subscriptions set
      amount = coalesce((p->>'amount')::numeric, amount),
      currency = coalesce(upper(p->>'currency'), currency),
      billing_cycle = coalesce(p->>'billing_cycle', billing_cycle),
      renews_on = coalesce((p->>'renews_on')::date, renews_on),
      notes = case when p ? 'notes' then p->>'notes' else notes end
    where id = v_row.id returning * into v_row;
  end if;
  update subscriptions set renews_on = next_renewal(renews_on, billing_cycle, v_today) where id = v_row.id returning * into v_row;
  perform sync_subscription_reminder(v_row.id);
  select * into v_row from subscriptions where id = v_row.id;
  return jsonb_build_object('action', 'saved', 'subscription', to_jsonb(v_row));
end;
$$;

