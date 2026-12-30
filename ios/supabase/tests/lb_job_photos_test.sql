-- Lawn Bros job photos + social pictures + metric aliases (migration 39). Run on a fresh DB with all migrations: prints ok:/FAIL lines.
\set ON_ERROR_STOP 0
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub','11111111-1111-1111-1111-111111111111', true);
-- canonical metrics
select case when lb_social_canonical_metrics('{"reactions":5,"hearts":7,"impressions":120,"views":100,"comments":null,"leads":1}') = '{"likes":7,"views":120,"leads":1}'::jsonb then 'ok: canonical' else 'FAIL canonical '||lb_social_canonical_metrics('{"reactions":5,"hearts":7,"impressions":120,"views":100,"comments":null,"leads":1}')::text end;
select case when lb_social_merge_metrics('{"reactions":9,"views":50}', '{"likes":4,"impressions":0,"comments":null}') = '{"likes":9,"views":50}'::jsonb then 'ok: merge keeps larger, alias, null' else 'FAIL merge '||lb_social_merge_metrics('{"reactions":9,"views":50}', '{"likes":4,"impressions":0,"comments":null}')::text end;
select case when lb_social_merge_metrics(null, null) = '{}'::jsonb then 'ok: merge nulls' else 'FAIL merge nulls' end;
-- photos
insert into lb_job_photos (id, job_ref, job_label, job_date, kind, storage_path, taken_at) values
 ('aaaaaaaa-0000-0000-0000-000000000001','J1','Smith: Lawn/Mowing','2026-12-20','before','11111111-1111-1111-1111-111111111111/J1/a.jpg','2026-12-20T15:00:00Z'),
 ('aaaaaaaa-0000-0000-0000-000000000002','J1','Smith: Lawn/Mowing','2026-12-20','after','11111111-1111-1111-1111-111111111111/J1/b.jpg','2026-12-20T16:00:00Z');
savepoint s1; -- expected error next: path outside the user's folder
insert into lb_job_photos (kind, storage_path) values ('before','22222222-2222-2222-2222-222222222222/x/a.jpg');
select 'FAIL path owner check';
rollback to s1;
select case when jsonb_array_length(ai_list_job_photos(null,null,null,true,null)) = 2 then 'ok: list unsaved' else 'FAIL list' end;
select case when ai_list_job_photos('smith','after',null,false,null)->0->>'suggested_folder' = 'Lawn Bros/Before and After/2026-12-20 Smith- Lawn-Mowing/after' then 'ok: folder' else 'FAIL folder '||(ai_list_job_photos('smith','after',null,false,null)->0->>'suggested_folder') end;
select case when ai_mark_job_photos_saved(array['aaaaaaaa-0000-0000-0000-000000000001','bbbbbbbb-0000-0000-0000-000000000009']::uuid[], 'C:/x') = '{"updated":1,"not_found":["bbbbbbbb-0000-0000-0000-000000000009"]}'::jsonb then 'ok: mark saved' else 'FAIL mark' end;
select case when jsonb_array_length(ai_list_job_photos(null,null,null,true,null)) = 1 then 'ok: unsaved filter' else 'FAIL unsaved' end;
-- mcp_call path
select case when jsonb_typeof(mcp_call('ai_mark_job_photos_saved','{"p_ids":["aaaaaaaa-0000-0000-0000-000000000002"]}')) = 'object' then 'ok: mcp_call uuid[]' else 'FAIL mcp' end;
select case when jsonb_array_length(mcp_call('ai_list_job_photos','{"p_not_saved_only":"true"}')) = 0 then 'ok: mcp_call bool' else 'FAIL mcp bool' end;
-- social posts with pictures
select ai_log_social_posts('[{"platform":"nextdoor","external_id":"nd1","caption":"Fresh cut","photo_ids":["aaaaaaaa-0000-0000-0000-000000000002","aaaaaaaa-0000-0000-0000-000000000001","cccccccc-0000-0000-0000-000000000000","junk"],"image_note":"Before and after of Smith lawn","metrics":{"reactions":3,"impressions":40}}]') is not null as logged \gset
select case when (select photo_ids from lb_social_posts where external_id='nd1') = array['aaaaaaaa-0000-0000-0000-000000000002','aaaaaaaa-0000-0000-0000-000000000001']::uuid[] then 'ok: photo ids own only, ordered' else 'FAIL photo ids' end;
select case when (select metrics from lb_social_posts where external_id='nd1') = '{"likes":3,"views":40}' then 'ok: nextdoor aliases' else 'FAIL aliases' end;
select case when (select count(*) from lb_job_photos where used_in_post_id is not null) = 2 then 'ok: used_in_post' else 'FAIL used' end;
select ai_update_social_metrics('[{"platform":"nextdoor","external_id":"nd1","metrics":{"hearts":2,"views":55}}]') is not null as u \gset
select case when (select metrics from lb_social_posts where external_id='nd1') = '{"likes":3,"views":55}' then 'ok: update merge' else 'FAIL update '||(select metrics::text from lb_social_posts where external_id='nd1') end;
select ai_log_social_posts('[{"platform":"nextdoor","external_id":"nd1","caption":"Fresh cut 2"}]') is not null as u2 \gset
select case when cardinality((select photo_ids from lb_social_posts where external_id='nd1')) = 2 and (select image_note from lb_social_posts where external_id='nd1') is not null then 'ok: re-log keeps picture' else 'FAIL keep pic' end;
select case when jsonb_array_length(ai_list_social_posts()->0->'photos') = 2 and ai_list_social_posts()->0->'photos'->0->>'id' = 'aaaaaaaa-0000-0000-0000-000000000002' and ai_list_social_posts()->0->>'image_note' is not null then 'ok: list posts photos' else 'FAIL list posts' end;
insert into lb_job_photos (lead_ref, job_label, kind, storage_path, taken_at) values ('L9','Jones quote','quote_video','11111111-1111-1111-1111-111111111111/lead-L9/v.mov','2026-12-21T15:00:00Z');
select case when ai_list_job_photos('L9')->0->>'file_name' like '%quote_video%.mov' and ai_list_job_photos('L9')->0->>'suggested_folder' = 'Lawn Bros/Quotes/2026-12-21 Jones quote' then 'ok: quote video' else 'FAIL quote '||(ai_list_job_photos('L9')->0)::text end;
-- other user can't see
select set_config('request.jwt.claim.sub','22222222-2222-2222-2222-222222222222', true);
select case when jsonb_array_length(ai_list_job_photos()) = 0 then 'ok: rls' else 'FAIL rls' end;
select case when (ai_mark_job_photos_saved(array['aaaaaaaa-0000-0000-0000-000000000001']::uuid[]))->>'updated' = '0' then 'ok: rls mark' else 'FAIL rls mark' end;
reset role;
select case when not has_function_privilege('anon','ai_list_job_photos(text,text,timestamptz,boolean,integer)','execute') and has_function_privilege('authenticated','ai_mark_job_photos_saved(uuid[],text)','execute') then 'ok: grants' else 'FAIL grants' end;
rollback;
