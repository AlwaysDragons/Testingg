-- Link to-dos and reminders: finishing one finishes the other, reopening one reopens the other.
-- Applies to reminders tied to an item (reminders.item_id). Repeating reminders and habit items
-- (recurrence set) are left alone: they move to their next occurrence instead of being "done".
-- Each side only writes when the other actually differs, so the two triggers never loop.

create or replace function public.items_sync_reminders()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
begin
  if new.recurrence is not null or new.status is not distinct from old.status then
    return null;
  end if;
  if new.status = 'done' then
    update reminders set completed_at = coalesce(new.completed_at, now()),
                         sync_status = case when sync_status = 'pending_delete' then sync_status else 'pending_push' end,
                         source_modified_at = now()
    where item_id = new.id and user_id = new.user_id and completed_at is null and repeat_rule is null;
  elsif old.status = 'done' then
    update reminders set completed_at = null,
                         sync_status = case when sync_status = 'pending_delete' then sync_status else 'pending_push' end,
                         source_modified_at = now()
    where item_id = new.id and user_id = new.user_id and completed_at is not null and repeat_rule is null;
  end if;
  return null;
end;
$$;
drop trigger if exists items_sync_reminders on public.items;
create trigger items_sync_reminders after update of status on public.items
  for each row execute function public.items_sync_reminders();

create or replace function public.reminders_sync_item()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
begin
  if new.item_id is null or new.repeat_rule is not null
     or (new.completed_at is null) = (old.completed_at is null) then
    return null;
  end if;
  if new.completed_at is not null then
    update items set status = 'done', completed_at = coalesce(completed_at, new.completed_at)
    where id = new.item_id and user_id = new.user_id and status <> 'done' and recurrence is null;
  else
    update items set status = 'in_progress', completed_at = null
    where id = new.item_id and user_id = new.user_id and status = 'done' and recurrence is null;
  end if;
  return null;
end;
$$;
drop trigger if exists reminders_sync_item on public.reminders;
create trigger reminders_sync_item after update of completed_at on public.reminders
  for each row execute function public.reminders_sync_item();

-- A Hevy workout ticks off your gym habit for that day: habit items (recurrence set, not done) whose
-- title mentions gym / workout / lift / train, or that opt in with data.auto_log = 'workout'.
create or replace function public.workouts_log_gym_habit()
returns trigger
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_tz text := ai_tz();
  v_day date := (new.started_at at time zone v_tz)::date;
  v_item items;
begin
  for v_item in
    select * from items
    where user_id = new.user_id and recurrence is not null and status <> 'done'
      and (data->>'auto_log' = 'workout'
           or (coalesce(data->>'auto_log', '') <> 'off' and title ~* '\m(gym|workout|lift|lifting|train|training)\M'))
  loop
    if not exists (select 1 from logs where item_id = v_item.id and (logged_at at time zone v_tz)::date = v_day) then
      insert into logs (user_id, area_id, item_id, note, data, logged_at)
      values (new.user_id, v_item.area_id, v_item.id, new.title,
              jsonb_build_object('habit', true, 'workout_id', new.id), new.started_at);
    end if;
  end loop;
  return null;
end;
$$;
drop trigger if exists workouts_log_gym_habit on public.workouts;
create trigger workouts_log_gym_habit after insert on public.workouts
  for each row execute function public.workouts_log_gym_habit();
