-- People get an optional phone number so clients and friends can be called or texted in one tap.
-- Additive: a nullable column; ai_add_person accepts "phone" (empty string clears it).
alter table public.people add column if not exists phone text check (phone is null or length(phone) <= 40);

create or replace function public.ai_add_person(p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row people;
begin
  -- The app's editor sends the id (rename, replace gifts); the assistant matches by name.
  if p ? 'id' then
    select * into v_row from people where id = (p->>'id')::uuid;
    if v_row.id is null then raise exception 'person_not_found'; end if;
  else
    select * into v_row from people where lower(name) = lower(trim(p->>'name')) limit 1;
  end if;
  if v_row.id is null then
    insert into people (name, birthday, notes, gift_ideas, contact_every_days, phone)
    values (trim(p->>'name'), (p->>'birthday')::date, p->>'notes', coalesce(p->'gift_ideas', '[]'), (p->>'contact_every_days')::int, nullif(btrim(p->>'phone'), ''))
    returning * into v_row;
  else
    update people set
      name = case when p ? 'id' then coalesce(nullif(trim(p->>'name'), ''), name) else name end,
      birthday = case when p ? 'birthday' then (p->>'birthday')::date else birthday end,
      notes = case when p ? 'notes' then p->>'notes' else notes end,
      gift_ideas = case when p ? 'id' and jsonb_typeof(p->'gift_ideas') = 'array' then p->'gift_ideas'
        when p ? 'gift_ideas' then (select coalesce(jsonb_agg(distinct g), '[]') from jsonb_array_elements(gift_ideas || (p->'gift_ideas')) g) else gift_ideas end,
      contact_every_days = case when p ? 'contact_every_days' then (p->>'contact_every_days')::int else contact_every_days end,
      phone = case when p ? 'phone' then nullif(btrim(p->>'phone'), '') else phone end
    where id = v_row.id returning * into v_row;
  end if;
  perform sync_birthday_reminder(v_row.id);
  select * into v_row from people where id = v_row.id;
  return jsonb_build_object('action', 'saved', 'person', to_jsonb(v_row));
end;
$$;
