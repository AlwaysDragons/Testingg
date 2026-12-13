-- Friend tracker tests. Run on a DB with all migrations (see TESTING.md / scratch harness).
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select pg_temp.ok((ai_log_interaction('{"person":"Jake","note":"bowling"}')->>'person_created')::boolean, 'new name creates the person');
select pg_temp.ok((select count(*) from people where name = 'Jake') = 1, 'one Jake');
select pg_temp.ok(not (ai_log_interaction('{"person":"jake ","kind":"call","note":"caught up"}')->>'person_created')::boolean, 'case/space-insensitive match');
select pg_temp.ok((select count(*) from people where lower(name) = 'jake') = 1, 'still one Jake');
select pg_temp.ok((select last_contacted > now() - interval '1 minute' from people where name = 'Jake'), 'last_contacted updated');
select ai_log_interaction(jsonb_build_object('person', 'Mia', 'note', 'concert', 'happened_at', (now() - interval '45 days')::text));
select pg_temp.ok((select (now() - last_contacted) > interval '44 days' from people where name = 'Mia'), 'backdated hangout sets last_contacted to then');
select ai_log_interaction(jsonb_build_object('person', 'Mia', 'note', 'older', 'happened_at', (now() - interval '90 days')::text));
select pg_temp.ok((select (now() - last_contacted) < interval '46 days' from people where name = 'Mia'), 'older entry does not move last_contacted back');
-- list: Mia (45d, due by default 30) before Jake (today)
select pg_temp.ok((ai_list_friends()->0->>'name') = 'Mia' and (ai_list_friends()->0->>'due')::boolean, 'longest-since first and due');
select pg_temp.ok((ai_list_friends()->0->'last'->>'note') = 'concert' and (ai_list_friends()->0->>'days_since')::int between 44 and 46, 'latest interaction + days');
select pg_temp.ok(not (ai_list_friends()->1->>'due')::boolean, 'Jake not due');
select pg_temp.ok(not (ai_list_friends(null)->0->>'due')::boolean, 'no default cadence → only explicit cadences are due');
-- history
select pg_temp.ok(jsonb_array_length(ai_person_history('Jake')->'interactions') = 2 and (ai_person_history('Jake')->'interactions'->0->>'kind') = 'call', 'history newest first');
select pg_temp.ok(not (ai_person_history('Jake')->'interactions'->0 ? 'user_id'), 'history hides user_id');
-- delete newest → last_contacted falls back
delete from interactions where person_id = (select id from people where name='Jake') and kind = 'call';
select pg_temp.ok((select last_contacted = (select max(happened_at) from interactions i where i.person_id = people.id) from people where name='Jake'), 'delete recomputes last_contacted');
-- ai_log_contact (swipe "talked today") keeps working and now records history; never creates people
select ai_log_contact('Mia');
select pg_temp.ok((select count(*) from interactions where person_id = (select id from people where name='Mia')) = 3, 'log_contact adds an interaction');
do $$ begin perform ai_log_contact('Nobody'); raise exception 'FAIL: created'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: log_contact unknown person errors (%)', sqlerrm; end $$;
do $$ begin perform ai_log_interaction('{"person":"Zed","create":false}'); raise exception 'FAIL: created'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: create=false respected'; end $$;
do $$ begin perform ai_log_interaction('{"person":"Jake","kind":"party"}'); raise exception 'FAIL: kind'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: bad kind rejected'; end $$;
do $$ begin perform ai_log_interaction(jsonb_build_object('person','Jake','happened_at',(now()+interval '3 days')::text)); raise exception 'FAIL: future'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: future rejected'; end $$;
-- isolation
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
select pg_temp.ok(jsonb_array_length(ai_list_friends()) = 0, 'other user sees nobody');
do $$ begin perform ai_person_history('Jake'); raise exception 'FAIL: saw Jake'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: other user cannot read history'; end $$;
do $$ begin insert into interactions(person_id) values ((select id from people limit 1)); raise notice 'ok: (no person visible)'; exception when others then raise notice 'ok: cross-user insert blocked (%)', sqlerrm; end $$;
reset role;
select set_config('t.jake', (select id::text from people where name='Jake'), false);
do $$ begin
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', true);
  insert into interactions(person_id) values (current_setting('t.jake')::uuid);
  raise exception 'FAIL: inserted interaction for another user''s person';
exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: cannot attach to someone else''s person (%)', sqlerrm;
end $$;
