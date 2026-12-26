-- Lawn Bros social: posts made, scheduled or planned by the user's automated posting tasks (Claude scheduled
-- tasks that write Facebook / Instagram / Nextdoor / TikTok / Google Business posts), reported through the
-- Forge MCP connector (log_social_posts, update_social_metrics, list_social_posts, get_social_summary) and
-- shown in Lawn Bros → Social. Forge only records what the tasks report: nothing here posts anything.
-- Follower counts are not stored here: record them with record_metric in the Lawn Bros area
-- (e.g. name "followers_instagram").
-- Purely additive: one new table and four new ai_* functions; nothing existing changes.

create table if not exists public.lb_social_posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  platform text not null check (platform in ('facebook', 'instagram', 'nextdoor', 'tiktok', 'google_business', 'x', 'youtube', 'other')),
  status text not null default 'posted' check (status in ('idea', 'draft', 'scheduled', 'posted', 'failed')),
  title text check (title is null or length(title) <= 300),
  caption text check (caption is null or length(caption) <= 10000),
  media_urls jsonb not null default '[]' check (jsonb_typeof(media_urls) = 'array'),
  post_url text check (post_url is null or length(post_url) <= 2000),
  external_id text check (external_id is null or length(external_id) <= 200),
  scheduled_for timestamptz,
  posted_at timestamptz,
  task_name text check (task_name is null or length(task_name) <= 120),
  campaign text check (campaign is null or length(campaign) <= 120),
  metrics jsonb not null default '{}' check (jsonb_typeof(metrics) = 'object'),
  metrics_updated_at timestamptz,
  notes text check (notes is null or length(notes) <= 4000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
-- De-dupe keys: the platform's own post id, else the post's link.
create unique index if not exists lb_social_posts_external_uidx on public.lb_social_posts (user_id, platform, external_id) where external_id is not null;
create unique index if not exists lb_social_posts_url_uidx on public.lb_social_posts (user_id, platform, post_url) where post_url is not null;
create index if not exists lb_social_posts_user_posted_idx on public.lb_social_posts (user_id, posted_at desc);

alter table public.lb_social_posts enable row level security;
drop trigger if exists set_updated_at on public.lb_social_posts;
create trigger set_updated_at before update on public.lb_social_posts for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.lb_social_posts;
create policy "own rows" on public.lb_social_posts for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.lb_social_posts to authenticated;

-- Realtime: the Social tab updates when a task logs a post.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'lb_social_posts') then
    alter publication supabase_realtime add table public.lb_social_posts;
  end if;
end;
$$;

-- Metrics merge: numbers keep the larger value (counters only grow; a smaller number is usually a stale read),
-- anything else takes the incoming value; keys only in the old object stay. Mirrored by mergeMetrics in
-- functions/ai-agent/social_tools.ts (tested there).
create or replace function public.lb_social_merge_metrics(p_old jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path = public
as $$
  select coalesce(p_old, '{}'::jsonb) || coalesce((
    select jsonb_object_agg(n.key,
      case when jsonb_typeof(n.value) = 'number' and jsonb_typeof(p_old -> n.key) = 'number'
           then to_jsonb(greatest((n.value)::text::numeric, (p_old ->> n.key)::numeric))
           else n.value end)
    from jsonb_each(coalesce(p_new, '{}'::jsonb)) n
    where n.value <> 'null'::jsonb), '{}'::jsonb);
$$;

-- Status never moves back from posted to idea/draft/scheduled (a task re-logging an old plan); failed and posted always apply.
create or replace function public.lb_social_next_status(p_old text, p_new text)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when p_new is null then p_old
    when p_old = 'posted' and p_new in ('idea', 'draft', 'scheduled') then p_old
    else p_new end;
$$;

-- log_social_posts: upsert each post by (platform, external_id), else (platform, post_url), else insert.
-- On update, fields not sent (or sent empty) keep their stored value; metrics merge as above.
create or replace function public.ai_log_social_posts(p_posts jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_p jsonb;
  v_old lb_social_posts;
  v_id uuid;
  v_platform text;
  v_status text;
  v_ext text;
  v_url text;
  v_metrics jsonb;
  v_media jsonb;
  v_inserted int := 0;
  v_updated int := 0;
  v_ids jsonb := '[]';
begin
  if v_uid is null then raise exception 'not_signed_in'; end if;
  if jsonb_typeof(p_posts) <> 'array' or jsonb_array_length(p_posts) = 0 then raise exception 'posts_required'; end if;
  if jsonb_array_length(p_posts) > 50 then raise exception 'too_many_posts: send at most 50 per call'; end if;

  for v_p in select * from jsonb_array_elements(p_posts) loop
    v_platform := lower(btrim(v_p ->> 'platform'));
    v_status := nullif(lower(btrim(coalesce(v_p ->> 'status', ''))), '');
    v_ext := nullif(btrim(coalesce(v_p ->> 'external_id', '')), '');
    v_url := nullif(btrim(coalesce(v_p ->> 'post_url', '')), '');
    v_metrics := case when jsonb_typeof(v_p -> 'metrics') = 'object' then v_p -> 'metrics' else '{}'::jsonb end;
    v_media := case when jsonb_typeof(v_p -> 'media_urls') = 'array' and jsonb_array_length(v_p -> 'media_urls') > 0 then v_p -> 'media_urls' end;
    v_old := null;

    if v_ext is not null then
      select * into v_old from lb_social_posts where user_id = v_uid and platform = v_platform and external_id = v_ext for update;
    end if;
    if v_old.id is null and v_url is not null then
      select * into v_old from lb_social_posts where user_id = v_uid and platform = v_platform and post_url = v_url for update;
    end if;

    if v_old.id is null then
      v_status := coalesce(v_status, 'posted');
      insert into lb_social_posts (platform, status, title, caption, media_urls, post_url, external_id, scheduled_for, posted_at,
                                   task_name, campaign, metrics, metrics_updated_at, notes)
      values (v_platform, v_status,
              nullif(btrim(coalesce(v_p ->> 'title', '')), ''),
              nullif(btrim(coalesce(v_p ->> 'caption', '')), ''),
              coalesce(v_media, '[]'::jsonb), v_url, v_ext,
              (v_p ->> 'scheduled_for')::timestamptz,
              coalesce((v_p ->> 'posted_at')::timestamptz, case when v_status = 'posted' then now() end),
              nullif(btrim(coalesce(v_p ->> 'task_name', '')), ''),
              nullif(btrim(coalesce(v_p ->> 'campaign', '')), ''),
              lb_social_merge_metrics('{}'::jsonb, v_metrics),
              case when v_metrics <> '{}'::jsonb then now() end,
              nullif(btrim(coalesce(v_p ->> 'notes', '')), ''))
      returning id into v_id;
      v_inserted := v_inserted + 1;
    else
      v_status := lb_social_next_status(v_old.status, v_status);
      update lb_social_posts set
        status = v_status,
        title = coalesce(nullif(btrim(coalesce(v_p ->> 'title', '')), ''), v_old.title),
        caption = coalesce(nullif(btrim(coalesce(v_p ->> 'caption', '')), ''), v_old.caption),
        media_urls = coalesce(v_media, v_old.media_urls),
        post_url = coalesce(v_old.post_url, v_url),
        external_id = coalesce(v_old.external_id, v_ext),
        scheduled_for = coalesce((v_p ->> 'scheduled_for')::timestamptz, v_old.scheduled_for),
        posted_at = coalesce((v_p ->> 'posted_at')::timestamptz, v_old.posted_at, case when v_status = 'posted' then now() end),
        task_name = coalesce(nullif(btrim(coalesce(v_p ->> 'task_name', '')), ''), v_old.task_name),
        campaign = coalesce(nullif(btrim(coalesce(v_p ->> 'campaign', '')), ''), v_old.campaign),
        metrics = lb_social_merge_metrics(v_old.metrics, v_metrics),
        metrics_updated_at = case when v_metrics <> '{}'::jsonb then now() else v_old.metrics_updated_at end,
        notes = coalesce(nullif(btrim(coalesce(v_p ->> 'notes', '')), ''), v_old.notes)
      where id = v_old.id
      returning id into v_id;
      v_updated := v_updated + 1;
    end if;
    v_ids := v_ids || to_jsonb(v_id);
  end loop;

  return jsonb_build_object('inserted', v_inserted, 'updated', v_updated, 'ids', v_ids);
end;
$$;

-- update_social_metrics: find each post by id, else (platform, external_id), else (platform, post_url); merge metrics.
create or replace function public.ai_update_social_metrics(p_updates jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_u jsonb;
  v_i int := 0;
  v_id uuid;
  v_as_of timestamptz;
  v_updated int := 0;
  v_missing jsonb := '[]';
begin
  if v_uid is null then raise exception 'not_signed_in'; end if;
  if jsonb_typeof(p_updates) <> 'array' or jsonb_array_length(p_updates) = 0 then raise exception 'updates_required'; end if;
  if jsonb_array_length(p_updates) > 100 then raise exception 'too_many_updates: send at most 100 per call'; end if;

  for v_u in select * from jsonb_array_elements(p_updates) loop
    v_id := null;
    if v_u ? 'id' then
      select id into v_id from lb_social_posts where user_id = v_uid and id = (v_u ->> 'id')::uuid;
    elsif v_u ? 'external_id' then
      select id into v_id from lb_social_posts
       where user_id = v_uid and platform = lower(btrim(v_u ->> 'platform')) and external_id = btrim(v_u ->> 'external_id');
    elsif v_u ? 'post_url' then
      select id into v_id from lb_social_posts
       where user_id = v_uid and post_url = btrim(v_u ->> 'post_url')
         and (not v_u ? 'platform' or platform = lower(btrim(v_u ->> 'platform')))
       order by created_at limit 1;
    end if;

    if v_id is null then
      v_missing := v_missing || to_jsonb(v_i);
    else
      v_as_of := coalesce((v_u ->> 'as_of')::timestamptz, now());
      update lb_social_posts set
        metrics = lb_social_merge_metrics(metrics, coalesce(v_u -> 'metrics', '{}'::jsonb)),
        metrics_updated_at = greatest(coalesce(metrics_updated_at, v_as_of), v_as_of)
      where id = v_id;
      v_updated := v_updated + 1;
    end if;
    v_i := v_i + 1;
  end loop;

  return jsonb_build_object('updated', v_updated, 'not_found', v_missing);
end;
$$;

-- list_social_posts: newest first by when it posted (or is scheduled, or was logged). Captions are cut to 300
-- characters (enough to avoid repeating a topic).
create or replace function public.ai_list_social_posts(
  p_platform text default null,
  p_status text default null,
  p_since timestamptz default null,
  p_limit integer default 30
)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(jsonb_agg(r order by r_when desc), '[]'::jsonb)
  from (
    select jsonb_build_object(
      'id', p.id, 'platform', p.platform, 'status', p.status, 'title', p.title,
      'caption', left(p.caption, 300), 'caption_truncated', coalesce(length(p.caption) > 300, false),
      'media_count', jsonb_array_length(p.media_urls), 'post_url', p.post_url, 'external_id', p.external_id,
      'scheduled_for', p.scheduled_for, 'posted_at', p.posted_at, 'task_name', p.task_name, 'campaign', p.campaign,
      'metrics', p.metrics, 'metrics_updated_at', p.metrics_updated_at, 'notes', p.notes, 'created_at', p.created_at
    ) as r, coalesce(p.posted_at, p.scheduled_for, p.created_at) as r_when
    from lb_social_posts p
    where p.user_id = auth.uid()
      and (p_platform is null or p.platform = lower(p_platform))
      and (p_status is null or p.status = lower(p_status))
      and (p_since is null or coalesce(p.posted_at, p.scheduled_for, p.created_at) >= p_since)
    order by coalesce(p.posted_at, p.scheduled_for, p.created_at) desc
    limit least(greatest(coalesce(p_limit, 30), 1), 100)
  ) x;
$$;

-- get_social_summary: counts per platform and status, and metric totals of posts posted in the last N days.
-- Only sums what was reported: a metric no post reported is left out (not zero).
create or replace function public.ai_social_summary(p_days integer default 7)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  with period as (
    select now() - make_interval(days => least(greatest(coalesce(p_days, 7), 1), 365)) as since
  ), posts as (
    select p.* from lb_social_posts p, period
    where p.user_id = auth.uid() and coalesce(p.posted_at, p.scheduled_for, p.created_at) >= period.since
  ), totals as (
    select m.key, sum((m.value)::text::numeric) as total
    from posts p, jsonb_each(p.metrics) m
    where p.status = 'posted' and jsonb_typeof(m.value) = 'number'
    group by m.key
  )
  select jsonb_build_object(
    'days', least(greatest(coalesce(p_days, 7), 1), 365),
    'since', (select since from period),
    'posted', (select count(*) from posts where status = 'posted'),
    'by_platform', coalesce((
      select jsonb_object_agg(platform, counts) from (
        select platform, jsonb_object_agg(status, n) as counts
        from (select platform, status, count(*) as n from posts group by platform, status) s
        group by platform) bp), '{}'::jsonb),
    'metric_totals', coalesce((select jsonb_object_agg(key, total) from totals), '{}'::jsonb),
    'scheduled_upcoming', (select count(*) from lb_social_posts where user_id = auth.uid() and status = 'scheduled' and scheduled_for >= now())
  );
$$;

revoke execute on function public.ai_log_social_posts(jsonb) from public, anon;
revoke execute on function public.ai_update_social_metrics(jsonb) from public, anon;
revoke execute on function public.ai_list_social_posts(text, text, timestamptz, integer) from public, anon;
revoke execute on function public.ai_social_summary(integer) from public, anon;
grant execute on function public.ai_log_social_posts(jsonb) to authenticated;
grant execute on function public.ai_update_social_metrics(jsonb) to authenticated;
grant execute on function public.ai_list_social_posts(text, text, timestamptz, integer) to authenticated;
grant execute on function public.ai_social_summary(integer) to authenticated;

-- down:
-- drop function if exists public.ai_social_summary(integer);
-- drop function if exists public.ai_list_social_posts(text, text, timestamptz, integer);
-- drop function if exists public.ai_update_social_metrics(jsonb);
-- drop function if exists public.ai_log_social_posts(jsonb);
-- drop function if exists public.lb_social_next_status(text, text);
-- drop function if exists public.lb_social_merge_metrics(jsonb, jsonb);
-- alter publication supabase_realtime drop table public.lb_social_posts;
-- drop table if exists public.lb_social_posts;
