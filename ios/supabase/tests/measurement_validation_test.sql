-- ai_log_measurement rejects blank types and non-positive / non-finite values.
\set ON_ERROR_STOP 1
create or replace function pg_temp.ok(c boolean, msg text) returns void language plpgsql as $$ begin if not c then raise exception 'FAIL: %', msg; end if; raise notice 'ok: %', msg; end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
do $$ declare v float8; begin
  foreach v in array array[-70, 0, 'NaN'::float8, 'Infinity'::float8] loop
    begin perform ai_log_measurement('waist', v, 'cm'); raise exception 'FAIL: saved %', v;
    exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: % rejected (%)', v, sqlerrm; end;
  end loop;
end $$;
do $$ begin perform ai_log_measurement('  ', 80, 'cm'); raise exception 'FAIL: saved'; exception when raise_exception then if sqlerrm like 'FAIL%' then raise; end if; raise notice 'ok: blank type rejected (%)', sqlerrm; end $$;
select pg_temp.ok((select count(*) from body_measurements) = 0, 'nothing saved');
select pg_temp.ok((ai_log_measurement(' Waist ', 81.5, 'cm')->'measurement'->>'type') = 'waist', 'valid measurement saved');
