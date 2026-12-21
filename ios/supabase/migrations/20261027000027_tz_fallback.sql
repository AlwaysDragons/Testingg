-- ai_tz(): fall back to UTC when the stored timezone isn't one Postgres knows (a typo, or a zone newer than the
-- server's tzdata). Before, every ai_* function that does "now() at time zone ai_tz()" errored for that user.
create or replace function public.ai_tz()
returns text
language plpgsql
stable
set search_path = public
as $$
declare
  v text;
begin
  select nullif(trim(timezone), '') into v from user_settings where user_id = auth.uid();
  if v is null then return 'UTC'; end if;
  perform now() at time zone v;
  return v;
exception when invalid_parameter_value then
  return 'UTC';
end;
$$;
