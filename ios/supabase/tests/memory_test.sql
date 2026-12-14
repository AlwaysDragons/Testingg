-- Phase 20 memory tests. Run on a fresh DB with all migrations.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select pg_temp.ok((ai_remember('Mrs. Lopez: mow every other Friday, $45, gate code 1234', 'business', 3)->>'action') = 'saved', 'saves a memory');
select pg_temp.ok((ai_remember('  mrs. lopez: mow every other friday, $45, gate code 1234 ', null, 1)->>'action') = 'updated', 'same text updates, no duplicate');
select pg_temp.ok((select count(*) from memories) = 1 and (select importance from memories) = 1 and (select category from memories) = 'business', 'one row, importance changed, category kept');
select ai_remember('Bench PR 225 x 3', 'gym', 2);
select ai_remember('Idea: offer pine straw bundles in spring', 'ideas', 1);
select pg_temp.ok(jsonb_array_length(ai_recall('lopez')) = 1, 'recall by word');
select pg_temp.ok(jsonb_array_length(ai_recall('friday mowing')) = 1, 'recall by any word');
select pg_temp.ok(jsonb_array_length(ai_recall(null, 'gym')) = 1, 'recall by category');
select pg_temp.ok((ai_recall()->0->>'category') = 'gym', 'most important first');
select pg_temp.ok(ai_memory_context() like '%[gym] Bench PR 225 x 3%', 'context lists memories');
select pg_temp.ok((ai_forget((select id from memories where category = 'ideas'))->>'action') = 'forgotten', 'forget');
select pg_temp.ok((select count(*) from memories) = 2, 'two left');
do $$ begin perform ai_remember('   '); raise exception 'FAIL: blank saved'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: blank rejected'; end $$;
-- another user sees nothing
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
select pg_temp.ok(jsonb_array_length(ai_recall()) = 0 and ai_memory_context() is null, 'RLS isolates memories');
-- fixes (migration 18)
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select ai_remember(E'Gate code\n4411 for Oak St', 'business');
select pg_temp.ok(ai_memory_context() like '%Gate code 4411 for Oak St%', 'newlines flattened in context');
select ai_remember('Discount 10% for seniors', 'business');
select pg_temp.ok(jsonb_array_length(ai_recall('10%')) = 1 and jsonb_array_length(ai_recall('%')) = 1, '% is literal in recall');
select pg_temp.ok(jsonb_array_length(ai_recall('oak_st')) = 0, '_ is literal in recall');
