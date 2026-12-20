-- Repeating reminders on specific weekdays (FREQ=WEEKLY;BYDAY=MO,WE,FR): completing one now moves to the
-- next listed day instead of jumping a whole week. Weeks are Monday-based for INTERVAL > 1 (same as the app).
-- Replaces rrule_next from 20261027000015_review_fixes.sql; everything else there is unchanged.
create or replace function public.rrule_next(p_rule text, p_from timestamptz, p_now timestamptz, p_tz text)
returns timestamptz
language plpgsql
stable
set search_path = public
as $$
declare
  v_tz text := coalesce(p_tz, 'UTC');
  v_rule text := upper(coalesce(p_rule, ''));
  v_freq text := substring(v_rule from 'FREQ=([A-Z]+)');
  v_int int := greatest(1, coalesce(substring(v_rule from 'INTERVAL=([0-9]+)')::int, 1));
  v_byday text := substring(v_rule from 'BYDAY=([A-Z,]+)');
  v_days int[];
  v_step interval;
  v_n int := 1;
  v_local timestamp;
  v_next timestamptz;
  v_d date;
begin
  if p_from is null then return null; end if;
  v_local := p_from at time zone v_tz;

  -- Weekly on listed days (0 = Sunday, like extract(dow)).
  if v_freq = 'WEEKLY' and v_byday is not null then
    select array_agg(array_position(array['SU','MO','TU','WE','TH','FR','SA'], d) - 1)
      into v_days from unnest(string_to_array(v_byday, ',')) d
      where d = any(array['SU','MO','TU','WE','TH','FR','SA']);
  end if;
  if v_days is not null and cardinality(v_days) > 0 then
    v_d := v_local::date + 1;
    while v_n < 5000 loop
      if extract(dow from v_d)::int = any(v_days)
         and ((date_trunc('week', v_d)::date - date_trunc('week', v_local)::date) / 7) % v_int = 0 then
        v_next := (v_d + v_local::time) at time zone v_tz;
        if v_next > p_now then return v_next; end if;
      end if;
      v_d := v_d + 1;
      v_n := v_n + 1;
    end loop;
    return null;
  end if;

  v_step := case v_freq
    when 'DAILY' then make_interval(days => v_int)
    when 'WEEKLY' then make_interval(weeks => v_int)
    when 'MONTHLY' then make_interval(months => v_int)
    when 'YEARLY' then make_interval(years => v_int)
  end;
  if v_step is null then return null; end if;
  -- Multiply from the original date so month ends don't drift (Jan 31 -> Feb 28 -> Mar 31).
  v_next := (v_local + v_step) at time zone v_tz;
  while v_next <= p_now and v_n < 5000 loop
    v_n := v_n + 1;
    v_next := (v_local + v_step * v_n) at time zone v_tz;
  end loop;
  return v_next;
end;
$$;

revoke all on function public.rrule_next(text, timestamptz, timestamptz, text) from public, anon;
grant execute on function public.rrule_next(text, timestamptz, timestamptz, text) to authenticated;
