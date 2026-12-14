-- Phase 22: email. Connect one or more Gmail accounts (read-only). The `email` Edge Function scans new
-- mail, asks Claude which messages matter, and stores only those as highlights. Full emails are never
-- stored: just sender, subject, a short snippet and why it matters.
--
-- Refresh tokens live in email_account_secrets, which has RLS on and NO policies or grants: only the
-- Edge Function (service role) can read it. The app never sees a token.

create table if not exists public.email_accounts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  provider text not null default 'gmail' check (provider in ('gmail')),
  email text not null,
  status text not null default 'active' check (status in ('active', 'needs_reconnect')),
  last_scanned_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, provider, email)
);
alter table public.email_accounts enable row level security;
drop trigger if exists set_updated_at on public.email_accounts;
create trigger set_updated_at before update on public.email_accounts for each row execute function public.set_updated_at();
drop policy if exists "own rows read" on public.email_accounts;
create policy "own rows read" on public.email_accounts for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "own rows delete" on public.email_accounts;
create policy "own rows delete" on public.email_accounts for delete to authenticated using (user_id = (select auth.uid()));
grant select, delete on public.email_accounts to authenticated;   -- accounts are added only by the Edge Function

create table if not exists public.email_account_secrets (
  account_id uuid primary key references public.email_accounts (id) on delete cascade,
  refresh_token text not null,
  updated_at timestamptz not null default now()
);
alter table public.email_account_secrets enable row level security;
revoke all on public.email_account_secrets from public, anon, authenticated;

create table if not exists public.email_highlights (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  account_id uuid not null references public.email_accounts (id) on delete cascade,
  message_id text not null,
  thread_id text,
  from_name text,
  from_email text,
  subject text,
  snippet text check (snippet is null or length(snippet) <= 400),
  received_at timestamptz not null,
  category text not null default 'other' check (category in ('business', 'people', 'bills', 'personal', 'other')),
  why text check (why is null or length(why) <= 300),
  action text check (action is null or length(action) <= 200),
  importance smallint not null default 2 check (importance between 1 and 3),
  dismissed boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (account_id, message_id)
);
create index if not exists email_highlights_user_idx on public.email_highlights (user_id, dismissed, received_at desc);
alter table public.email_highlights enable row level security;
drop trigger if exists set_updated_at on public.email_highlights;
create trigger set_updated_at before update on public.email_highlights for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.email_highlights;
create policy "own rows" on public.email_highlights for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, update, delete on public.email_highlights to authenticated;

-- Important emails for the AI: newest first, not dismissed unless asked.
create or replace function public.ai_list_emails(p_days int default 7, p_include_dismissed boolean default false, p_limit int default 30)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', h.id, 'account', a.email, 'from', coalesce(h.from_name, h.from_email), 'from_email', h.from_email,
    'subject', h.subject, 'snippet', h.snippet, 'received_at', h.received_at, 'category', h.category,
    'why', h.why, 'action', h.action, 'importance', h.importance, 'dismissed', h.dismissed
  ) order by h.importance desc, h.received_at desc), '[]')
  from (
    select * from email_highlights
    where received_at > now() - make_interval(days => greatest(1, least(coalesce(p_days, 7), 90)))
      and (p_include_dismissed or not dismissed)
    order by importance desc, received_at desc
    limit greatest(1, least(coalesce(p_limit, 30), 100))
  ) h
  join email_accounts a on a.id = h.account_id;
$$;

create or replace function public.ai_dismiss_email(p_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
begin
  update email_highlights set dismissed = true where id = p_id;
  return jsonb_build_object('action', case when found then 'dismissed' else 'none' end);
end;
$$;

grant execute on function public.ai_list_emails(int, boolean, int) to authenticated;
grant execute on function public.ai_dismiss_email(uuid) to authenticated;
