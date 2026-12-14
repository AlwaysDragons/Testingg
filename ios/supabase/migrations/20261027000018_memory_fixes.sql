-- Memory fixes (auto-improve loop).
-- 1. Memory context flattens newlines so one memory stays one line in the chat prompt.
create or replace function public.ai_memory_context()
returns text
language sql
stable
security invoker
set search_path = public
as $$
  select string_agg('- [' || category || '] ' || regexp_replace(text, '\s*[\r\n]+\s*', ' ', 'g') || ' (id ' || id || ')',
                    E'\n' order by importance desc, updated_at desc)
  from (select * from memories order by importance desc, updated_at desc limit 40) m;
$$;

-- 2. Recall treats % and _ in the query as plain text (they were wildcards).
create or replace function public.ai_recall(p_query text default null, p_category text default null, p_limit int default 30)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  with q as (select lower(regexp_replace(btrim(coalesce(p_query, '')), '([\\%_])', '\\\1', 'g')) as s)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'text', text, 'category', category, 'importance', importance,
                                               'updated', (updated_at at time zone ai_tz())::date)), '[]')
  from (
    select m.* from memories m, q
    where (p_category is null or m.category = p_category)
      and (q.s = '' or lower(m.text) like '%' || q.s || '%'
           or exists (select 1 from regexp_split_to_table(q.s, '\s+') w where length(w) > 2 and lower(m.text) like '%' || w || '%'))
    order by m.importance desc, m.updated_at desc
    limit greatest(1, least(coalesce(p_limit, 30), 100))
  ) r;
$$;
