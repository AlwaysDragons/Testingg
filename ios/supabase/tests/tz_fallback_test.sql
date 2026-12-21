-- ai_tz falls back to UTC for unknown timezones.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
insert into user_settings (user_id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
update user_settings set timezone = 'America/New_York';
select pg_temp.ok(ai_tz() = 'America/New_York', 'valid zone kept');
update user_settings set timezone = 'America/New York';
select pg_temp.ok(ai_tz() = 'UTC', 'unknown zone falls back to UTC');
select pg_temp.ok(ai_daily_briefing() is not null, 'briefing works with a bad zone');
select pg_temp.ok((ai_weekly_review()->>'week_start') is not null, 'weekly review works with a bad zone');
update user_settings set timezone = '  ';
select pg_temp.ok(ai_tz() = 'UTC', 'blank zone falls back to UTC');
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
select pg_temp.ok(ai_tz() = 'UTC', 'no settings row → UTC');
