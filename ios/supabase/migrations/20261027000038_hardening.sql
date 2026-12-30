-- Hardening from a read-only review of migrations 01-37 against the Supabase security and performance
-- advisors' checks. NOT APPLIED: review it, then run `supabase db push` yourself.
-- Additive and reversible: no table, column, row, policy or bucket is changed or removed.
--
-- 1. A fixed search_path on the three functions that had none (advisor: function_search_path_mutable).
--    They only use built-ins (now(), make_date, extract, intervals), so '' changes nothing they do.
-- 2. No EXECUTE for anon / PUBLIC on functions in public (advisor: functions callable by anon). The app,
--    the assistant and the Claude connector all call as `authenticated`, so whatever that role could run
--    before (directly or through PUBLIC) gets an explicit grant first; service_role likewise.
--    connector_key_user stays revoked from authenticated (as 13_claude_connector.sql set it).
--    Extension functions are left alone.
-- 3. Indexes for foreign keys that had none (advisor: unindexed_foreign_keys), so deleting an area or an
--    item doesn't scan reminders, captures, subscriptions and workouts.
--
-- Already fine (checked): RLS on every table, policies use (select auth.uid()), private storage buckets
-- with per-user folders, security definer functions set search_path, ai_* names are unique.
--
-- Undo:
--   alter function public.set_updated_at() reset search_path;
--   alter function public.next_birthday(date, date) reset search_path;
--   alter function public.next_renewal(date, text, date) reset search_path;
--   grant execute on all functions in schema public to anon;   -- only if something relied on anon RPCs
--   drop index if exists public.workouts_area_fk_idx, public.reminders_item_fk_idx, public.reminders_area_fk_idx,
--     public.captures_routed_area_fk_idx, public.captures_routed_item_fk_idx, public.subscriptions_area_fk_idx;

-- 1. search_path -----------------------------------------------------------------------------------------

alter function public.set_updated_at() set search_path = '';
alter function public.next_birthday(date, date) set search_path = '';
alter function public.next_renewal(date, text, date) set search_path = '';

-- 2. EXECUTE grants --------------------------------------------------------------------------------------

do $$
declare
  f record;
  has_service boolean := exists (select 1 from pg_roles where rolname = 'service_role');
  has_auth boolean := exists (select 1 from pg_roles where rolname = 'authenticated');
  has_anon boolean := exists (select 1 from pg_roles where rolname = 'anon');
begin
  for f in
    select p.oid, p.oid::regprocedure as sig
    from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.prokind = 'f'
      and not exists (select 1 from pg_depend d
                      where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
  loop
    -- Keep what the signed-in roles could already run (often only through PUBLIC).
    if has_auth and has_function_privilege('authenticated', f.oid, 'execute') then
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
    if has_service and has_function_privilege('service_role', f.oid, 'execute') then
      execute format('grant execute on function %s to service_role', f.sig);
    end if;
    execute format('revoke execute on function %s from public', f.sig);
    if has_anon then execute format('revoke execute on function %s from anon', f.sig); end if;
  end loop;
end;
$$;

-- 3. Foreign key indexes (partial: most rows have no link) ------------------------------------------------

create index if not exists workouts_area_fk_idx on public.workouts (area_id, user_id) where area_id is not null;
create index if not exists reminders_item_fk_idx on public.reminders (item_id, user_id) where item_id is not null;
create index if not exists reminders_area_fk_idx on public.reminders (area_id, user_id) where area_id is not null;
create index if not exists captures_routed_area_fk_idx on public.captures (routed_area_id, user_id) where routed_area_id is not null;
create index if not exists captures_routed_item_fk_idx on public.captures (routed_item_id, user_id) where routed_item_id is not null;
create index if not exists subscriptions_area_fk_idx on public.subscriptions (area_id, user_id) where area_id is not null;
