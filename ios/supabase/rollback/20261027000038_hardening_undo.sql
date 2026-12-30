-- Exact undo for 20261027000038_hardening.sql, captured from production 2026-12-30 before applying.
-- Restores every anon/PUBLIC execute grant that existed, resets search_path, drops the new indexes.

grant execute on function public.set_updated_at() to anon, public;
grant execute on function public.handle_new_user() to anon, public;
grant execute on function public.ai_submit_checkin(jsonb) to anon, public;
grant execute on function public.rollup_parent_progress() to anon, public;
grant execute on function public.next_renewal(date,text,date) to anon, public;
grant execute on function public.next_birthday(date,date) to anon, public;
grant execute on function public.rrule_next(text,timestamp with time zone,timestamp with time zone) to anon, public;
grant execute on function public.interactions_check_person() to anon, public;
grant execute on function public.interactions_touch_person() to anon, public;
grant execute on function public.ai_find_person(text,boolean) to anon, public;
grant execute on function public.ai_get_context() to anon, public;
grant execute on function public.ai_log_interaction(jsonb) to anon, public;
grant execute on function public.ai_list_friends(integer,integer) to anon, public;
grant execute on function public.ai_person_history(text,integer) to anon, public;
grant execute on function public.ai_update_area(text,jsonb) to anon, public;
grant execute on function public.ai_update_interaction(uuid,jsonb) to anon, public;
grant execute on function public.ai_delete_interaction(uuid) to anon, public;
grant execute on function public.items_reopen_progress() to anon, public;
grant execute on function public.ai_end_focus_at(timestamp with time zone) to anon, public;
grant execute on function public.ai_remember(text,text,integer,uuid) to anon, public;
grant execute on function public.ai_forget(uuid) to anon, public;
grant execute on function public.ai_memory_context() to anon, public;
grant execute on function public.ai_find_metric(text,text,date) to anon, public;
grant execute on function public.ai_correct_metric(text,double precision,text,text,date) to anon, public;
grant execute on function public.ai_delete_metric(text,text,date) to anon, public;
grant execute on function public.ai_update_log(uuid,jsonb) to anon, public;
grant execute on function public.ai_delete_log(uuid) to anon, public;
grant execute on function public.ai_recall(text,text,integer) to anon, public;
grant execute on function public.items_sync_reminders() to anon, public;
grant execute on function public.reminders_sync_item() to anon, public;
grant execute on function public.workouts_log_gym_habit() to anon, public;
grant execute on function public.ai_remove_person(text) to anon, public;
grant execute on function public.chat_threads_touch() to anon, public;
grant execute on function public.lb_social_merge_metrics(jsonb,jsonb) to anon, public;
grant execute on function public.lb_social_next_status(text,text) to anon, public;

alter function public.set_updated_at() reset search_path;
alter function public.next_birthday(date, date) reset search_path;
alter function public.next_renewal(date, text, date) reset search_path;
drop index if exists public.workouts_area_fk_idx, public.reminders_item_fk_idx, public.reminders_area_fk_idx, public.captures_routed_area_fk_idx, public.captures_routed_item_fk_idx, public.subscriptions_area_fk_idx;
