-- Phase 19: friend tracker. Every hangout, call or text is a row in `interactions` (who, when, what you
-- did). people.last_contacted follows the newest interaction automatically, so "who haven't I talked to
-- in a while" is one sorted list. Typing a new name creates the person.

create table if not exists public.interactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  person_id uuid not null references public.people (id) on delete cascade,
  kind text not null default 'hangout' check (kind in ('hangout', 'call', 'text', 'other')),
  note text check (note is null or length(note) <= 2000),
  happened_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists interactions_person_idx on public.interactions (person_id, happened_at desc);
create index if not exists interactions_user_idx on public.interactions (user_id, happened_at desc);

alter table public.interactions enable row level security;
drop trigger if exists set_updated_at on public.interactions;
create trigger set_updated_at before update on public.interactions for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.interactions;
create policy "own rows" on public.interactions for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.interactions to authenticated;

-- An interaction may only point at one of your own people.
create or replace function public.interactions_check_person()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
begin
  if not exists (select 1 from people where id = new.person_id and user_id = new.user_id) then
    raise exception 'person_not_found';
  end if;
  return new;
end;
$$;
drop trigger if exists interactions_check_person on public.interactions;
create trigger interactions_check_person before insert or update of person_id, user_id on public.interactions
  for each row execute function public.interactions_check_person();

-- people.last_contacted = newest interaction (kept in sync on insert, edit and delete).
create or replace function public.interactions_touch_person()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
begin
  update people p set last_contacted = (select max(happened_at) from interactions i where i.person_id = p.id)
   where p.id in (case when tg_op <> 'INSERT' then old.person_id end, case when tg_op <> 'DELETE' then new.person_id end)
     -- Keep a last_contacted that predates the history (set before this feature) unless something newer exists.
     and (tg_op = 'DELETE' or tg_op = 'UPDATE' or p.last_contacted is null or p.last_contacted < new.happened_at);
  return null;
end;
$$;
drop trigger if exists interactions_touch_person on public.interactions;
create trigger interactions_touch_person after insert or update of happened_at, person_id or delete on public.interactions
  for each row execute function public.interactions_touch_person();

-- Find a person by id or (case-insensitive) name; optionally create them.
create or replace function public.ai_find_person(p_person text, p_create boolean default false)
returns people
language plpgsql
security invoker
set search_path = public
as $$
declare
  v people;
  v_name text := left(trim(coalesce(p_person, '')), 80);
begin
  if v_name = '' then raise exception 'person_required'; end if;
  if v_name ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    select * into v from people where id = v_name::uuid;
  end if;
  if v.id is null then
    select * into v from people where lower(name) = lower(v_name) order by created_at limit 1;
  end if;
  if v.id is null and p_create then
    insert into people (name) values (v_name) returning * into v;
  end if;
  if v.id is null then raise exception 'person_not_found: %', v_name; end if;
  return v;
end;
$$;

-- Log a hangout / call / text. p: {person, kind?, note?, happened_at?, create?}. Creates the person
-- unless create is false.
create or replace function public.ai_log_interaction(p jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_person people;
  v_kind text := coalesce(nullif(p->>'kind', ''), 'hangout');
  v_at timestamptz := coalesce(nullif(p->>'happened_at', '')::timestamptz, now());
  v_row interactions;
  v_created boolean;
begin
  if v_kind not in ('hangout', 'call', 'text', 'other') then raise exception 'invalid_kind: %', v_kind; end if;
  if v_at > now() + interval '1 day' then raise exception 'happened_at_in_future'; end if;
  v_created := not exists (select 1 from people where lower(name) = lower(trim(p->>'person')) or id::text = p->>'person');
  v_person := ai_find_person(p->>'person', coalesce((p->>'create')::boolean, true));
  insert into interactions (person_id, kind, note, happened_at)
  values (v_person.id, v_kind, nullif(trim(p->>'note'), ''), v_at)
  returning * into v_row;
  select * into v_person from people where id = v_person.id;
  return jsonb_build_object('action', 'logged', 'person_created', v_created,
    'person', jsonb_build_object('id', v_person.id, 'name', v_person.name, 'last_contacted', v_person.last_contacted),
    'interaction', to_jsonb(v_row));
end;
$$;

-- Everyone, longest-since-contact first, with their latest interaction. "due" = past their keep-in-touch
-- cadence, or past p_default_days when they have none (null = only explicit cadences count).
create or replace function public.ai_list_friends(p_default_days int default 30, p_limit int default 200)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(jsonb_agg(x order by (x->>'due')::boolean desc, (x->>'days_since')::int desc nulls first, x->>'name'), '[]')
  from (
    select jsonb_build_object(
      'id', p.id, 'name', p.name, 'last_contacted', p.last_contacted,
      'days_since', ((now() at time zone ai_tz())::date - (p.last_contacted at time zone ai_tz())::date),
      'contact_every_days', p.contact_every_days,
      'due', coalesce(p.last_contacted < now() - make_interval(days => coalesce(p.contact_every_days, p_default_days)),
                      p.contact_every_days is not null or p_default_days is not null),
      'last', (select jsonb_build_object('kind', i.kind, 'note', i.note, 'happened_at', i.happened_at)
                 from interactions i where i.person_id = p.id order by i.happened_at desc limit 1),
      'count_90d', (select count(*) from interactions i where i.person_id = p.id and i.happened_at > now() - interval '90 days')
    ) x
    from people p
    order by p.last_contacted nulls first
    limit greatest(1, least(coalesce(p_limit, 200), 1000))
  ) t;
$$;

-- One person's history, newest first.
create or replace function public.ai_person_history(p_person text, p_limit int default 20)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v people := ai_find_person(p_person, false);
begin
  return jsonb_build_object(
    'person', jsonb_build_object('id', v.id, 'name', v.name, 'last_contacted', v.last_contacted,
                                 'birthday', v.birthday, 'notes', v.notes, 'contact_every_days', v.contact_every_days),
    'interactions', coalesce((select jsonb_agg(to_jsonb(i) - 'user_id' order by i.happened_at desc)
                                from (select * from interactions where person_id = v.id
                                      order by happened_at desc limit greatest(1, least(coalesce(p_limit, 20), 200))) i), '[]'));
end;
$$;

-- The old one-tap "talked today" now records an interaction too (history instead of appending to notes).
create or replace function public.ai_log_contact(p_person text, p_note text default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_res jsonb;
begin
  v_res := ai_log_interaction(jsonb_build_object('person', p_person, 'kind', 'other', 'note', p_note, 'create', false));
  return jsonb_build_object('action', 'logged', 'person', (select to_jsonb(p) from people p where id = (v_res->'person'->>'id')::uuid));
end;
$$;

grant execute on function public.ai_find_person(text, boolean) to authenticated;
grant execute on function public.ai_log_interaction(jsonb) to authenticated;
grant execute on function public.ai_list_friends(int, int) to authenticated;
grant execute on function public.ai_person_history(text, int) to authenticated;
