-- Weekly review always covers a Monday–Sunday week.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select pg_temp.ok((ai_weekly_review('2026-12-21')->>'week_start') = '2026-12-21', 'Monday kept');
select pg_temp.ok((ai_weekly_review('2026-12-23')->>'week_start') = '2026-12-21' and (ai_weekly_review('2026-12-23')->>'week_end') = '2026-12-27', 'Wednesday snaps to Monday');
select pg_temp.ok((ai_weekly_review('2026-12-27')->>'week_start') = '2026-12-21', 'Sunday belongs to the week before it');
select pg_temp.ok(extract(isodow from (ai_weekly_review()->>'week_start')::date) = 1, 'default week starts Monday');
insert into checkins (type, mood, date) values ('morning', 4, '2026-12-22'), ('morning', 2, '2026-12-28');
select pg_temp.ok((ai_weekly_review('2026-12-24')->'checkins'->>'count')::int = 1, 'only that week''s check-ins');
