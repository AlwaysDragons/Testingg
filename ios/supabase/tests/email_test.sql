-- Phase 22 email tests. Run on a fresh DB with all migrations.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
-- The Edge Function (service role) adds an account, its token and highlights.
insert into auth.users (id) values ('22222222-2222-2222-2222-222222222222') on conflict do nothing;
insert into auth.users (id) values ('11111111-1111-1111-1111-111111111111') on conflict do nothing;
insert into email_accounts (id, user_id, email) values ('aaaaaaaa-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', 'me@gmail.com');
insert into email_account_secrets values ('aaaaaaaa-0000-0000-0000-000000000001', 'refresh-secret');
insert into email_highlights (user_id, account_id, message_id, from_name, subject, received_at, category, why, importance)
values ('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-0000-0000-0000-000000000001', 'm1', 'Mrs. Lopez', 'Can you come Friday?', now() - interval '1 hour', 'business', 'Client asking to book', 3),
       ('11111111-1111-1111-1111-111111111111', 'aaaaaaaa-0000-0000-0000-000000000001', 'm2', 'Power Co', 'Bill due', now() - interval '20 days', 'bills', 'Old bill', 2);
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
select pg_temp.ok(jsonb_array_length(ai_list_emails()) = 1 and (ai_list_emails()->0->>'account') = 'me@gmail.com', 'recent highlights with account');
select pg_temp.ok(jsonb_array_length(ai_list_emails(30)) = 2, 'wider range');
select pg_temp.ok((ai_dismiss_email((select id from email_highlights where message_id = 'm1'))->>'action') = 'dismissed', 'dismiss');
select pg_temp.ok(jsonb_array_length(ai_list_emails()) = 0 and jsonb_array_length(ai_list_emails(7, true)) = 1, 'dismissed hidden unless asked');
-- Revoked in the migration; RLS with no policies also hides every row (the harness re-grants table privileges).
do $$ declare n int; begin select count(*) into n from email_account_secrets; if n > 0 then raise exception 'FAIL: token readable'; end if; raise notice 'ok: tokens not readable by the app';
exception when insufficient_privilege then raise notice 'ok: tokens not readable by the app'; end $$;
do $$ begin insert into email_accounts (email) values ('x@gmail.com'); raise exception 'FAIL: app inserted account'; exception when insufficient_privilege then raise notice 'ok: app cannot add accounts'; end $$;
select pg_temp.ok((select count(*) from email_accounts) = 1, 'sees own account');
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
select pg_temp.ok((select count(*) from email_accounts) = 0 and jsonb_array_length(ai_list_emails(90, true)) = 0, 'other user sees nothing');
reset role;
delete from email_accounts where email = 'me@gmail.com';
select pg_temp.ok((select count(*) from email_account_secrets) = 0 and (select count(*) from email_highlights) = 0, 'disconnect removes token and highlights');
