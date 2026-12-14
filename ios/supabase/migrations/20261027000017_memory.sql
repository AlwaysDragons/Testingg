-- Phase 20: AI memory. Short facts the assistant keeps between chats (clients, who to call, jobs,
-- gym milestones, ideas). The assistant saves only what matters; the top memories ride along with
-- every chat turn. The user can see and delete them in Settings.

create table if not exists public.memories (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  text text not null check (length(btrim(text)) between 1 and 500),
  category text not null default 'other' check (category in ('business', 'people', 'gym', 'health', 'ideas', 'personal', 'other')),
  importance smallint not null default 2 check (importance between 1 and 3),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists memories_user_idx on public.memories (user_id, importance desc, updated_at desc);

alter table public.memories enable row level security;
drop trigger if exists set_updated_at on public.memories;
create trigger set_updated_at before update on public.memories for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.memories;
create policy "own rows" on public.memories for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.memories to authenticated;

-- Save or update one memory. Same text (case-insensitive) updates instead of duplicating.
-- Capped at 300 per user so the list stays curated.
create or replace function public.ai_remember(p_text text, p_category text default null, p_importance int default null, p_id uuid default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_row memories;
  v_text text := btrim(coalesce(p_text, ''));
begin
  if v_text = '' then raise exception 'text_required'; end if;
  if p_id is null then
    select * into v_row from memories where lower(text) = lower(v_text) limit 1;
  else
    select * into v_row from memories where id = p_id;
    if v_row.id is null then raise exception 'memory_not_found'; end if;
  end if;
  if v_row.id is not null then
    update memories set text = v_text, category = coalesce(p_category, category),
      importance = coalesce(p_importance, importance)
    where id = v_row.id returning * into v_row;
    return jsonb_build_object('action', 'updated', 'memory', to_jsonb(v_row));
  end if;
  if (select count(*) from memories) >= 300 then raise exception 'memory_full: forget something first'; end if;
  insert into memories (text, category, importance)
  values (v_text, coalesce(p_category, 'other'), coalesce(p_importance, 2))
  returning * into v_row;
  return jsonb_build_object('action', 'saved', 'memory', to_jsonb(v_row));
end;
$$;

create or replace function public.ai_forget(p_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
begin
  delete from memories where id = p_id;
  return jsonb_build_object('action', case when found then 'forgotten' else 'none' end);
end;
$$;

-- Search memories by words in the text and/or category. No query: the most important first.
create or replace function public.ai_recall(p_query text default null, p_category text default null, p_limit int default 30)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'text', text, 'category', category, 'importance', importance,
                                               'updated', (updated_at at time zone ai_tz())::date)), '[]')
  from (
    select * from memories
    where (p_category is null or category = p_category)
      and (p_query is null or btrim(p_query) = '' or text ilike '%' || btrim(p_query) || '%'
           or exists (select 1 from regexp_split_to_table(lower(btrim(p_query)), '\s+') w where length(w) > 2 and lower(text) like '%' || w || '%'))
    order by importance desc, updated_at desc
    limit greatest(1, least(coalesce(p_limit, 30), 100))
  ) m;
$$;

-- What the chat sees each turn: up to 40 memories, most important and most recent first.
create or replace function public.ai_memory_context()
returns text
language sql
stable
security invoker
set search_path = public
as $$
  select string_agg('- [' || category || '] ' || text || ' (id ' || id || ')', E'\n' order by importance desc, updated_at desc)
  from (select * from memories order by importance desc, updated_at desc limit 40) m;
$$;

grant execute on function public.ai_remember(text, text, int, uuid) to authenticated;
grant execute on function public.ai_forget(uuid) to authenticated;
grant execute on function public.ai_recall(text, text, int) to authenticated;
grant execute on function public.ai_memory_context() to authenticated;
