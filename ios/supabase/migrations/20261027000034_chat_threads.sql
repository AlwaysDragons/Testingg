-- Chat history: separate conversations ("New chat", history, rename, delete, search).
-- Purely additive. Existing ai_messages keep thread_id null and stay together as the default
-- conversation ("Earlier chat"); nothing is moved, rewritten or deleted.

create table if not exists public.chat_threads (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  title text not null default 'New chat' check (length(btrim(title)) between 1 and 200),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, user_id)
);
create index if not exists chat_threads_user_idx on public.chat_threads (user_id, updated_at desc);

alter table public.chat_threads enable row level security;
drop trigger if exists set_updated_at on public.chat_threads;
create trigger set_updated_at before update on public.chat_threads for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.chat_threads;
create policy "own rows" on public.chat_threads for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.chat_threads to authenticated;

-- Nullable: old rows (and an app or function that doesn't send a thread yet) stay in the default chat.
-- The composite key means a message can only point at one of your own threads. Deleting a thread
-- never deletes its messages by itself: they fall back to the default chat (thread_id set to null).
alter table public.ai_messages add column if not exists thread_id uuid;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'ai_messages_thread_fk') then
    alter table public.ai_messages add constraint ai_messages_thread_fk
      foreign key (thread_id, user_id) references public.chat_threads (id, user_id) on delete set null (thread_id);
  end if;
end;
$$;
create index if not exists ai_messages_thread_time_idx on public.ai_messages (user_id, thread_id, created_at desc);

-- A new message moves its chat to the top of the history list.
create or replace function public.chat_threads_touch()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.thread_id is not null then
    update public.chat_threads set updated_at = now() where id = new.thread_id and user_id = new.user_id;
  end if;
  return new;
end;
$$;
drop trigger if exists chat_threads_touch on public.ai_messages;
create trigger chat_threads_touch after insert on public.ai_messages for each row execute function public.chat_threads_touch();

-- Realtime: the history list updates when a chat is renamed or added on another device.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'chat_threads') then
    alter publication supabase_realtime add table public.chat_threads;
  end if;
end;
$$;
