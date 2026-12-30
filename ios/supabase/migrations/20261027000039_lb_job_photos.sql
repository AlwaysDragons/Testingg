-- Lawn Bros job photos: quick before / after pictures taken in Forge (Lawn Bros → camera), so the user's Claude
-- tasks can pull them to the computer (list_job_photos → download the signed URLs → mark_job_photos_saved) and
-- use real job photos in posts. Each logged social post can now also record its picture (photo_ids / image_url /
-- image_note) next to its caption.
-- NOT APPLIED: review it, then run `supabase db push` yourself.
--
-- Additive and reversible:
--   * new table public.lb_job_photos (RLS own rows), indexes, updated_at trigger, realtime; also holds quote
--     photos / short quote videos of leads and customers (kind quote / quote_video, lead_ref / customer_ref)
--   * new PRIVATE storage bucket lb-job-photos, files under "<user_id>/<job>/<uuid>.jpg", per-user-folder policies
--   * three new nullable/defaulted columns on lb_social_posts (photo_ids, image_url, image_note)
--   * new functions ai_list_job_photos, ai_mark_job_photos_saved, lb_social_canonical_metrics
--   * ai_log_social_posts / ai_list_social_posts / lb_social_merge_metrics are replaced with the same signatures:
--     they also read/return the picture fields, and metric aliases (Nextdoor "reactions" / "hearts",
--     "impressions", ...) land on the shared names (likes, views, ...). Numbers still only grow; a null never
--     overwrites a number.
-- No existing row, column, policy or bucket is changed or removed.
--
-- Undo (run in order):
--   drop function if exists public.ai_mark_job_photos_saved(uuid[], text);
--   drop function if exists public.ai_list_job_photos(text, text, timestamptz, boolean, integer);
--   -- then re-run the definitions of ai_log_social_posts, ai_list_social_posts and lb_social_merge_metrics
--   -- from 20261027000037_lawnbros_social.sql (same signatures, so the grants stay), and:
--   drop function if exists public.lb_social_canonical_metrics(jsonb);
--   alter table public.lb_social_posts drop column if exists photo_ids, drop column if exists image_url, drop column if exists image_note;
--   alter publication supabase_realtime drop table public.lb_job_photos;
--   drop table if exists public.lb_job_photos;
--   drop policy if exists "lb job photos: read" on storage.objects;
--   drop policy if exists "lb job photos: upload" on storage.objects;
--   drop policy if exists "lb job photos: update" on storage.objects;
--   drop policy if exists "lb job photos: delete" on storage.objects;
--   -- the bucket can only be deleted once it's empty (Storage → lb-job-photos → delete files first):
--   delete from storage.buckets where id = 'lb-job-photos';

-- 1. Table ------------------------------------------------------------------------------------------------

create table if not exists public.lb_job_photos (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  -- The Lawn Bros job id from the Sheet backend (the backend itself is untouched), or null for "No job".
  job_ref text check (job_ref is null or length(job_ref) <= 200),
  -- "Smith · Lawn Mowing" as shown in the app, so the computer folder has a readable name.
  job_label text check (job_label is null or length(job_label) <= 300),
  -- The job's day (YYYY-MM-DD) when known; folder names use it.
  job_date date,
  -- Leads and customers being quoted (Lawn Bros → lead / customer → Quote photos): the lead's id or the
  -- customer's key in the Sheet backend.
  lead_ref text check (lead_ref is null or length(lead_ref) <= 200),
  customer_ref text check (customer_ref is null or length(customer_ref) <= 200),
  -- before / after / other for jobs; quote (photo) and quote_video (a short .mov / .mp4) for quotes.
  kind text not null default 'other' check (kind in ('before', 'after', 'other', 'quote', 'quote_video')),
  storage_path text not null check (length(storage_path) between 3 and 500 and storage_path not like '%..%'),
  taken_at timestamptz not null default now(),
  note text check (note is null or length(note) <= 2000),
  saved_to_computer_at timestamptz,
  saved_folder text check (saved_folder is null or length(saved_folder) <= 500),
  used_in_post_id uuid references public.lb_social_posts (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- The file always sits in the owner's own folder of the bucket.
  constraint lb_job_photos_path_owner check (split_part(storage_path, '/', 1) = user_id::text)
);
create unique index if not exists lb_job_photos_path_uidx on public.lb_job_photos (user_id, storage_path);
create index if not exists lb_job_photos_user_taken_idx on public.lb_job_photos (user_id, taken_at desc);
create index if not exists lb_job_photos_user_job_idx on public.lb_job_photos (user_id, job_ref);
create index if not exists lb_job_photos_user_lead_idx on public.lb_job_photos (user_id, lead_ref) where lead_ref is not null;
create index if not exists lb_job_photos_unsaved_idx on public.lb_job_photos (user_id, taken_at) where saved_to_computer_at is null;
create index if not exists lb_job_photos_post_fk_idx on public.lb_job_photos (used_in_post_id);

alter table public.lb_job_photos enable row level security;
drop trigger if exists set_updated_at on public.lb_job_photos;
create trigger set_updated_at before update on public.lb_job_photos for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.lb_job_photos;
create policy "own rows" on public.lb_job_photos for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.lb_job_photos to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'lb_job_photos') then
    alter publication supabase_realtime add table public.lb_job_photos;
  end if;
end;
$$;

-- 2. Private bucket ---------------------------------------------------------------------------------------
-- Same shape as 20261027000002_storage.sql: private, files under "<user_id>/...", the app and the tools read
-- them through short-lived signed URLs only.

do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public)
    values ('lb-job-photos', 'lb-job-photos', false)
    on conflict (id) do update set public = false;

    drop policy if exists "lb job photos: read" on storage.objects;
    create policy "lb job photos: read" on storage.objects for select to authenticated
      using (bucket_id = 'lb-job-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
    drop policy if exists "lb job photos: upload" on storage.objects;
    create policy "lb job photos: upload" on storage.objects for insert to authenticated
      with check (bucket_id = 'lb-job-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
    drop policy if exists "lb job photos: update" on storage.objects;
    create policy "lb job photos: update" on storage.objects for update to authenticated
      using (bucket_id = 'lb-job-photos' and (storage.foldername(name))[1] = (select auth.uid())::text)
      with check (bucket_id = 'lb-job-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
    drop policy if exists "lb job photos: delete" on storage.objects;
    create policy "lb job photos: delete" on storage.objects for delete to authenticated
      using (bucket_id = 'lb-job-photos' and (storage.foldername(name))[1] = (select auth.uid())::text);
  end if;
end;
$$;

-- 3. Pictures on social posts -----------------------------------------------------------------------------

alter table public.lb_social_posts add column if not exists photo_ids uuid[] not null default '{}';
alter table public.lb_social_posts add column if not exists image_url text;
alter table public.lb_social_posts add column if not exists image_note text;
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'lb_social_posts_picture_check') then
    alter table public.lb_social_posts add constraint lb_social_posts_picture_check check (
      cardinality(photo_ids) <= 10
      and (image_url is null or length(image_url) <= 2000)
      and (image_note is null or length(image_note) <= 1000));
  end if;
end;
$$;

-- 4. Metric names -----------------------------------------------------------------------------------------
-- Platforms name the same counter differently (Nextdoor: "reactions" / hearts and "impressions"; others:
-- like_count, plays, ...). Aliases land on the shared names the app and summaries read; when several aliases
-- of one name come in, the largest wins. Nulls are dropped. Mirrored by canonicalMetrics in
-- functions/ai-agent/social_tools.ts and LBSocialLogic.metricAliases in the app (both tested).
create or replace function public.lb_social_canonical_metrics(p jsonb)
returns jsonb
language sql
immutable
set search_path = public
as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
  from (
    select k,
           case when bool_and(jsonb_typeof(value) = 'number')
                then to_jsonb(max((value)::text::numeric))
                else (array_agg(value order by (jsonb_typeof(value) = 'number') desc))[1] end as v
    from (
      select case lower(e.key)
               when 'reactions' then 'likes' when 'reaction_count' then 'likes' when 'reactions_count' then 'likes'
               when 'hearts' then 'likes' when 'heart_count' then 'likes' when 'loves' then 'likes'
               when 'like_count' then 'likes' when 'likes_count' then 'likes' when 'thanks' then 'likes'
               when 'impressions' then 'views' when 'impression_count' then 'views' when 'view_count' then 'views'
               when 'views_count' then 'views' when 'video_views' then 'views' when 'plays' then 'views' when 'seen' then 'views'
               when 'comment_count' then 'comments' when 'comments_count' then 'comments' when 'replies' then 'comments'
               when 'share_count' then 'shares' when 'shares_count' then 'shares' when 'reposts' then 'shares'
               else e.key end as k,
             e.value
      from jsonb_each(case when jsonb_typeof(p) = 'object' then p else '{}'::jsonb end) e
      where e.value <> 'null'::jsonb
    ) a
    group by k
  ) b;
$$;

-- Same rule as before (numbers keep the larger value, anything else takes the incoming value, keys only in the
-- old object stay, nulls never overwrite), on canonical names: a stored "reactions" becomes "likes" on its
-- next update, and a later "likes" can't go below it.
create or replace function public.lb_social_merge_metrics(p_old jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path = public
as $$
  with o as (select public.lb_social_canonical_metrics(coalesce(p_old, '{}'::jsonb)) as j),
       n as (select public.lb_social_canonical_metrics(coalesce(p_new, '{}'::jsonb)) as j)
  select (select j from o) || coalesce((
    select jsonb_object_agg(e.key,
      case when jsonb_typeof(e.value) = 'number' and jsonb_typeof((select j from o) -> e.key) = 'number'
           then to_jsonb(greatest((e.value)::text::numeric, ((select j from o) ->> e.key)::numeric))
           else e.value end)
    from jsonb_each((select j from n)) e), '{}'::jsonb);
$$;

-- 5. log_social_posts / list_social_posts with the picture -------------------------------------------------

-- Only the user's own photo ids are kept (others are dropped), at most 10, in the order sent.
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
  v_photos uuid[];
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
    v_photos := null;
    if jsonb_typeof(v_p -> 'photo_ids') = 'array' and jsonb_array_length(v_p -> 'photo_ids') > 0 then
      select array_agg(ph.id order by s.ord) into v_photos
      from (select e.value as id_text, e.ord
              from jsonb_array_elements_text(v_p -> 'photo_ids') with ordinality e(value, ord)
             where e.value ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
             limit 10) s
      join lb_job_photos ph on ph.id = s.id_text::uuid and ph.user_id = v_uid;
    end if;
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
                                   task_name, campaign, metrics, metrics_updated_at, notes, photo_ids, image_url, image_note)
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
              nullif(btrim(coalesce(v_p ->> 'notes', '')), ''),
              coalesce(v_photos, '{}'),
              nullif(btrim(coalesce(v_p ->> 'image_url', '')), ''),
              nullif(btrim(coalesce(v_p ->> 'image_note', '')), ''))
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
        notes = coalesce(nullif(btrim(coalesce(v_p ->> 'notes', '')), ''), v_old.notes),
        photo_ids = case when cardinality(v_photos) > 0 then v_photos else v_old.photo_ids end,
        image_url = coalesce(nullif(btrim(coalesce(v_p ->> 'image_url', '')), ''), v_old.image_url),
        image_note = coalesce(nullif(btrim(coalesce(v_p ->> 'image_note', '')), ''), v_old.image_note)
      where id = v_old.id
      returning id into v_id;
      v_updated := v_updated + 1;
    end if;
    -- The photos remember the post they went into.
    if cardinality(v_photos) > 0 then
      update lb_job_photos set used_in_post_id = v_id where user_id = v_uid and id = any (v_photos);
    end if;
    v_ids := v_ids || to_jsonb(v_id);
  end loop;

  return jsonb_build_object('inserted', v_inserted, 'updated', v_updated, 'ids', v_ids);
end;
$$;

-- As before, plus the picture: photo_ids, image_url, image_note and `photos` (id, kind, storage_path of each
-- photo id). The tool layer swaps storage_path for a short-lived signed URL; the bucket stays private.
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
      'metrics', p.metrics, 'metrics_updated_at', p.metrics_updated_at, 'notes', p.notes, 'created_at', p.created_at,
      'photo_ids', to_jsonb(p.photo_ids), 'image_url', p.image_url, 'image_note', p.image_note,
      'photos', coalesce((
        select jsonb_agg(jsonb_build_object('id', ph.id, 'kind', ph.kind, 'job_label', ph.job_label, 'storage_path', ph.storage_path)
                         order by array_position(p.photo_ids, ph.id))
        from lb_job_photos ph where ph.user_id = p.user_id and ph.id = any (p.photo_ids)), '[]'::jsonb)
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

-- 6. Job photo tools --------------------------------------------------------------------------------------

-- list_job_photos: newest first. p_job matches the job id exactly or the label (case-insensitive, part of it).
-- suggested_folder is where the computer copy goes: "Lawn Bros/Before and After/<YYYY-MM-DD> <job>/<kind>".
create or replace function public.ai_list_job_photos(
  p_job text default null,
  p_kind text default null,
  p_since timestamptz default null,
  p_not_saved_only boolean default false,
  p_limit integer default 50
)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(jsonb_agg(r order by taken desc), '[]'::jsonb)
  from (
    select ph.taken_at as taken, jsonb_build_object(
      'id', ph.id, 'job_ref', ph.job_ref, 'lead_ref', ph.lead_ref, 'customer_ref', ph.customer_ref, 'job_label', ph.job_label, 'job_date', ph.job_date, 'kind', ph.kind,
      'storage_path', ph.storage_path, 'taken_at', ph.taken_at, 'note', ph.note,
      'saved_to_computer_at', ph.saved_to_computer_at, 'saved_folder', ph.saved_folder, 'used_in_post_id', ph.used_in_post_id,
      'file_name', to_char(ph.taken_at at time zone ai_tz(), 'YYYY-MM-DD_HH24MISS') || '_' || ph.kind || '_' || left(ph.id::text, 8)
        || coalesce(substring(ph.storage_path from '(\.[A-Za-z0-9]{2,4})$'), '.jpg'),
      'suggested_folder', case when ph.kind in ('quote', 'quote_video') then 'Lawn Bros/Quotes/' else 'Lawn Bros/Before and After/' end
        || to_char(coalesce(ph.job_date, (ph.taken_at at time zone ai_tz())::date), 'YYYY-MM-DD') || ' '
        || coalesce(nullif(btrim(left(regexp_replace(coalesce(ph.job_label, ''), '[\\/:*?"<>|\r\n\t]+', '-', 'g'), 80)), ''), 'No job')
        || case when ph.kind in ('quote', 'quote_video') then '' else '/' || ph.kind end
    ) as r
    from lb_job_photos ph
    where ph.user_id = auth.uid()
      and (p_job is null or btrim(p_job) = '' or ph.job_ref = btrim(p_job) or ph.lead_ref = btrim(p_job)
           or ph.customer_ref = btrim(p_job) or ph.job_label ilike '%' || btrim(p_job) || '%')
      and (p_kind is null or ph.kind = lower(p_kind))
      and (p_since is null or ph.taken_at >= p_since)
      and (not coalesce(p_not_saved_only, false) or ph.saved_to_computer_at is null)
    order by ph.taken_at desc
    limit least(greatest(coalesce(p_limit, 50), 1), 200)
  ) x;
$$;

-- mark_job_photos_saved: the computer has a copy. Returns {updated, not_found: [ids]}.
create or replace function public.ai_mark_job_photos_saved(p_ids uuid[], p_folder_note text default null)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_found uuid[];
begin
  if v_uid is null then raise exception 'not_signed_in'; end if;
  if p_ids is null or cardinality(p_ids) = 0 then raise exception 'ids_required'; end if;
  if cardinality(p_ids) > 200 then raise exception 'too_many_ids: send at most 200 per call'; end if;
  if p_folder_note is not null and length(p_folder_note) > 500 then raise exception 'folder_note_too_long: at most 500 characters'; end if;

  with u as (
    update lb_job_photos set
      saved_to_computer_at = now(),
      saved_folder = coalesce(nullif(btrim(coalesce(p_folder_note, '')), ''), saved_folder)
    where user_id = v_uid and id = any (p_ids)
    returning id
  )
  select coalesce(array_agg(id), '{}') into v_found from u;

  return jsonb_build_object(
    'updated', cardinality(v_found),
    'not_found', coalesce((select jsonb_agg(i) from unnest(p_ids) i where not (i = any (v_found))), '[]'::jsonb));
end;
$$;

-- 7. Grants: signed-in users only (20261027000038_hardening.sql took anon / PUBLIC off everything) ------------

revoke execute on function public.lb_social_canonical_metrics(jsonb) from public, anon;
revoke execute on function public.ai_list_job_photos(text, text, timestamptz, boolean, integer) from public, anon;
revoke execute on function public.ai_mark_job_photos_saved(uuid[], text) from public, anon;
grant execute on function public.lb_social_canonical_metrics(jsonb) to authenticated;
grant execute on function public.ai_list_job_photos(text, text, timestamptz, boolean, integer) to authenticated;
grant execute on function public.ai_mark_job_photos_saved(uuid[], text) to authenticated;
-- Replaced functions keep their grants (same signatures); restated so a fresh database matches.
revoke execute on function public.lb_social_merge_metrics(jsonb, jsonb) from public, anon;
revoke execute on function public.ai_log_social_posts(jsonb) from public, anon;
revoke execute on function public.ai_list_social_posts(text, text, timestamptz, integer) from public, anon;
grant execute on function public.lb_social_merge_metrics(jsonb, jsonb) to authenticated;
grant execute on function public.ai_log_social_posts(jsonb) to authenticated;
grant execute on function public.ai_list_social_posts(text, text, timestamptz, integer) to authenticated;
