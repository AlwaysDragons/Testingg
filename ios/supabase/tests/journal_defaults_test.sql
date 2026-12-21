-- ai_save_journal defaults the date to the user's today and rejects blank content.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
insert into user_settings (user_id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
update user_settings set timezone = 'Pacific/Kiritimati';  -- UTC+14: local date is usually not the UTC date
select pg_temp.ok((ai_save_journal(null, 'Quiet day.')->'journal'->>'date')::date = (now() at time zone 'Pacific/Kiritimati')::date, 'null date → local today');
do $$ begin perform ai_save_journal(null, '   '); raise exception 'FAIL: saved'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: blank content rejected (%)', sqlerrm; end $$;
select pg_temp.ok((select content from journal_entries) = 'Quiet day.', 'entry not wiped');
select pg_temp.ok((ai_save_journal('2026-01-05', 'Gym.')->>'action') = 'saved', 'explicit date still works');
update journal_entries set source = 'manual' where date = '2026-01-05';
select pg_temp.ok((ai_save_journal('2026-01-05', 'Overwrite')->>'action') = 'kept_manual', 'manual entry kept');
