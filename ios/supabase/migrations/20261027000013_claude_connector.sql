-- Claude connector (forge-mcp Edge Function): lets Claude (claude.ai, desktop, mobile) use the same
-- ai_* tools as the in-app assistant. You create a key in the app (Settings → Connect Claude); the
-- function maps the key to your user and runs every call as you (role authenticated, RLS applies).
-- Only a SHA-256 hash of each key is stored. Keys can be revoked any time.

create table if not exists public.connector_keys (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null default 'Claude',
  key_hash text not null unique,
  key_hint text not null,                 -- last 4 characters, to tell keys apart
  last_used_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.connector_keys enable row level security;
drop trigger if exists set_updated_at on public.connector_keys;
create trigger set_updated_at before update on public.connector_keys for each row execute function public.set_updated_at();
-- Read-only from the app: keys are created and revoked only through the functions below.
drop policy if exists "own keys" on public.connector_keys;
create policy "own keys" on public.connector_keys for select to authenticated using (user_id = (select auth.uid()));
revoke insert, update, delete on public.connector_keys from anon, authenticated;
grant select on public.connector_keys to authenticated;

-- New key. The plain key is returned once and never stored.
create or replace function public.create_connector_key(p_name text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_key text;
  v_id uuid;
begin
  if v_uid is null then raise exception 'not_signed_in'; end if;
  if (select count(*) from connector_keys where user_id = v_uid and revoked_at is null) >= 10 then
    raise exception 'too_many_keys: revoke one first';
  end if;
  -- 244 random bits from two v4 UUIDs (pg_strong_random).
  v_key := 'fk_' || replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');
  insert into connector_keys (user_id, name, key_hash, key_hint)
  values (v_uid, coalesce(nullif(left(trim(p_name), 40), ''), 'Claude'),
          encode(sha256(convert_to(v_key, 'UTF8')), 'hex'), right(v_key, 4))
  returning id into v_id;
  return jsonb_build_object('id', v_id, 'key', v_key);
end;
$$;

create or replace function public.revoke_connector_key(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  update connector_keys set revoked_at = coalesce(revoked_at, now())
   where id = p_id and user_id = auth.uid();
  if not found then raise exception 'key_not_found'; end if;
  return jsonb_build_object('action', 'revoked', 'id', p_id);
end;
$$;

-- Used only by the Edge Function's database connection: hash → user (null if unknown or revoked).
create or replace function public.connector_key_user(p_hash text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_uid uuid;
begin
  select id, user_id into v_id, v_uid from connector_keys where key_hash = p_hash and revoked_at is null;
  if v_id is not null then
    update connector_keys set last_used_at = now()
     where id = v_id and (last_used_at is null or last_used_at < now() - interval '1 minute');
  end if;
  return v_uid;
end;
$$;

revoke execute on function public.create_connector_key(text) from public, anon;
revoke execute on function public.revoke_connector_key(uuid) from public, anon;
revoke execute on function public.connector_key_user(text) from public, anon, authenticated;
grant execute on function public.create_connector_key(text) to authenticated;
grant execute on function public.revoke_connector_key(uuid) to authenticated;

-- Calls one ai_* function by name with named jsonb arguments, as the current user (security invoker).
-- The connector's tool layer validates arguments first; this only maps jsonb → typed parameters.
create or replace function public.mcp_call(p_fn text, p_args jsonb default '{}')
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_names text[];
  v_types oid[];
  v_parts text[] := '{}';
  v_key text;
  v_i int;
  v_type text;
  v_res jsonb;
begin
  if p_fn !~ '^ai_[a-z0-9_]+$' then raise exception 'unknown_function: %', p_fn; end if;
  if (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = p_fn) <> 1 then
    raise exception 'unknown_function: %', p_fn;
  end if;
  -- oidvector is 0-based; go through text for a normal 1-based array.
  select p.proargnames, string_to_array(nullif(p.proargtypes::text, ''), ' ')::oid[] into v_names, v_types
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = p_fn;

  for v_key in select jsonb_object_keys(coalesce(p_args, '{}')) loop
    v_i := array_position(v_names, v_key);
    if v_i is null or v_i > coalesce(array_length(v_types, 1), 0) then
      raise exception 'unknown_argument: %', v_key;
    end if;
    v_type := format_type(v_types[v_i], null);
    if v_type in ('jsonb', 'json') then
      v_parts := v_parts || format('%I => ($1->%L)::%s', v_key, v_key, v_type);
    elsif v_type like '%[]' then
      v_parts := v_parts || format('%I => (select array_agg(e) from jsonb_array_elements_text($1->%L) e)::%s', v_key, v_key, v_type);
    else
      v_parts := v_parts || format('%I => ($1->>%L)::%s', v_key, v_key, v_type);
    end if;
  end loop;

  execute format('select to_jsonb(public.%I(%s))', p_fn, array_to_string(v_parts, ', ')) using p_args into v_res;
  return v_res;
end;
$$;

revoke execute on function public.mcp_call(text, jsonb) from public, anon;
grant execute on function public.mcp_call(text, jsonb) to authenticated;

-- Current time in the user's timezone, so Claude can turn "tomorrow 3pm" into a timestamp.
create or replace function public.ai_get_context()
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_mode text;
begin
  select default_notify_mode into v_mode from user_settings where user_id = auth.uid();
  return jsonb_build_object(
    'now_utc', now(),
    'timezone', v_tz,
    'local_time', to_char(now() at time zone v_tz, 'YYYY-MM-DD"T"HH24:MI:SS'),
    'weekday', trim(to_char(now() at time zone v_tz, 'Day')),
    'utc_offset', to_char(now() at time zone v_tz - now() at time zone 'UTC', 'HH24:MI'),
    'default_notify_mode', coalesce(v_mode, 'app'));
end;
$$;
grant execute on function public.ai_get_context() to authenticated;
