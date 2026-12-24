-- Chat threads: old messages stay in the default chat, RLS per user, deleting a thread never deletes messages.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
insert into ai_messages (role, content) values ('user', 'old question'), ('assistant', 'old answer');
select pg_temp.ok((select count(*) from ai_messages where thread_id is null) = 2, 'messages without a thread stay in the default chat');
insert into chat_threads (id, title) values ('aaaaaaaa-0000-0000-0000-000000000001', 'Gym plan');
update chat_threads set updated_at = now() - interval '1 day';
insert into ai_messages (role, content, thread_id) values ('user', 'leg day?', 'aaaaaaaa-0000-0000-0000-000000000001');
select pg_temp.ok((select updated_at > now() - interval '1 minute' from chat_threads), 'a new message moves its chat to the top');
select pg_temp.ok((select count(*) from ai_messages where thread_id = 'aaaaaaaa-0000-0000-0000-000000000001') = 1, 'message saved in its thread');
do $$ begin insert into chat_threads (title) values ('   '); raise exception 'FAIL: blank title'; exception when check_violation then raise notice 'ok: blank title rejected'; end $$;
-- another user can't see or post into the thread
select set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
select pg_temp.ok((select count(*) from chat_threads) = 0 and (select count(*) from ai_messages) = 0, 'RLS isolates threads and messages');
do $$ begin insert into ai_messages (role, content, thread_id) values ('user', 'sneaky', 'aaaaaaaa-0000-0000-0000-000000000001'); raise exception 'FAIL: posted into another user''s thread'; exception when foreign_key_violation then raise notice 'ok: cannot post into another user''s thread'; end $$;
-- deleting the thread row alone keeps its messages (they fall back to the default chat)
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
delete from chat_threads where id = 'aaaaaaaa-0000-0000-0000-000000000001';
select pg_temp.ok((select count(*) from ai_messages) = 3 and (select count(*) from ai_messages where thread_id is null) = 3, 'deleting a thread keeps its messages');
select pg_temp.ok((select user_id from ai_messages where content = 'leg day?') = '11111111-1111-1111-1111-111111111111', 'user_id untouched by set null');
