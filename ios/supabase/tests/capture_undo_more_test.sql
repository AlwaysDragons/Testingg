-- Capture undo also removes hangouts, created people, and memories.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
create temp table r as select ai_log_interaction('{"person":"Rio","note":"pizza"}') j1,
  ai_remember('Rio likes thin crust') j2;
-- an existing friend with history, logged via capture
select ai_log_interaction('{"person":"Sam","note":"old"}');
insert into r (j1) select ai_log_interaction('{"person":"Sam","note":"gym"}');
insert into captures (raw_text, source, status, data)
select 'saw rio, pizza', 'text', 'sorted', jsonb_build_object('created', jsonb_build_array(
  jsonb_build_object('table','interactions','id', j1->'interaction'->>'id'),
  jsonb_build_object('table','people','id', j1->'person'->>'id'),
  jsonb_build_object('table','memories','id', j2->'memory'->>'id')))
from r where j2 is not null;
insert into captures (raw_text, source, status, data)
select 'gym with sam', 'text', 'sorted', jsonb_build_object('created', jsonb_build_array(
  jsonb_build_object('table','interactions','id', j1->'interaction'->>'id'),
  jsonb_build_object('table','people','id', j1->'person'->>'id')))
from r where j2 is null;
select pg_temp.ok((ai_undo_capture((select id from captures where raw_text like 'saw rio%'))->>'undone')::int = 3, 'three rows undone');
select pg_temp.ok(not exists (select 1 from people where name = 'Rio'), 'created person removed');
select pg_temp.ok(not exists (select 1 from memories where text like 'Rio%'), 'memory removed');
select ai_undo_capture((select id from captures where raw_text like 'gym with%'));
select pg_temp.ok(exists (select 1 from people where name = 'Sam'), 'person with other hangouts kept');
select pg_temp.ok((select count(*) from interactions i join people p on p.id = i.person_id where p.name = 'Sam') = 1, 'only the captured hangout removed');
select pg_temp.ok((select status from captures where raw_text like 'gym with%') = 'inbox', 'capture back in inbox');
