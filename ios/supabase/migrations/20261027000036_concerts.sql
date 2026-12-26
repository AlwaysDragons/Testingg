-- Concerts (Claude Duet): shows near Birmingham/Hoover AL that a scheduled Claude task finds every day and sends
-- through the Forge MCP connector (add_concerts). The app lists them, plays 30-second song previews and lets the
-- user say yes or no. Duet reads the decisions back (list_concert_decisions) so it stops sending shows he turned down.
--
-- Purely additive: one new table, its trigger/policy/grants, four functions. Nothing existing changes.
--
-- down:
--   drop function if exists public.ai_list_concerts(date, date, text);
--   drop function if exists public.ai_list_concert_decisions(date);
--   drop function if exists public.ai_add_concerts(jsonb);
--   drop function if exists public.concerts_merge_songs(jsonb, jsonb);
--   drop table if exists public.concerts;   -- also drops its trigger, policy, index and realtime membership

create table if not exists public.concerts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  artist text not null check (length(btrim(artist)) between 1 and 200),
  venue text not null check (length(btrim(venue)) between 1 and 200),
  city text default 'Birmingham, AL',
  show_date date not null,
  show_time time,
  genre text,
  why_fit text,                                 -- a few words from Claude Duet
  source text,                                  -- Songkick, JamBase, Ticketmaster, venue site
  recommended boolean not null default false,
  skip_reason text,                             -- why Duet wouldn't pick it, e.g. "country"
  -- 1 to 3 of {title, spotify_track_id, preview_url}; the app fills preview_url from the iTunes Search API once.
  songs jsonb not null default '[]' check (jsonb_typeof(songs) = 'array' and jsonb_array_length(songs) <= 3),
  decision text not null default 'pending' check (decision in ('pending', 'yes', 'no')),
  decided_at timestamptz,
  found_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- A decided show has a time; Undo (back to pending) clears it.
  constraint concerts_decided_at check ((decision = 'pending') = (decided_at is null)),
  -- Claude Duet's de-dupe key.
  constraint concerts_user_artist_venue_date_key unique (user_id, artist, venue, show_date)
);
create index if not exists concerts_user_date_idx on public.concerts (user_id, show_date);

alter table public.concerts enable row level security;
drop trigger if exists set_updated_at on public.concerts;
create trigger set_updated_at before update on public.concerts for each row execute function public.set_updated_at();
drop policy if exists "own rows" on public.concerts;
create policy "own rows" on public.concerts for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
grant select, insert, update, delete on public.concerts to authenticated;

-- Realtime: a show Duet sends while the app is open appears without a refresh.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'concerts') then
    alter publication supabase_realtime add table public.concerts;
  end if;
end;
$$;

-- Songs after an update: the sender's list in its order, keeping a preview_url (or Spotify id) already stored for a song
-- of the same title when the sender has none, so the app never has to look a preview up twice.
-- Mirrors mergeSongs in supabase/functions/ai-agent/concerts.ts.
create or replace function public.concerts_merge_songs(p_old jsonb, p_new jsonb)
returns jsonb
language sql
immutable
set search_path = public
as $$
  select coalesce(jsonb_agg(
           jsonb_build_object(
             'title', n.s->>'title',
             'spotify_track_id', coalesce(nullif(n.s->>'spotify_track_id', ''), nullif(o.s->>'spotify_track_id', '')),
             'preview_url', coalesce(nullif(n.s->>'preview_url', ''), nullif(o.s->>'preview_url', '')))
           order by n.ord), '[]'::jsonb)
  from jsonb_array_elements(case when jsonb_typeof(p_new) = 'array' then p_new else '[]'::jsonb end) with ordinality n(s, ord)
  left join lateral (
    select e as s from jsonb_array_elements(case when jsonb_typeof(p_old) = 'array' then p_old else '[]'::jsonb end) e
     where lower(btrim(e->>'title')) = lower(btrim(n.s->>'title'))
     limit 1
  ) o on true;
$$;

-- add_concerts: upsert on (user_id, artist, venue, show_date). On conflict only the keys the sender passed change;
-- decision and decided_at are never written here. Returns {inserted, updated}.
create or replace function public.ai_add_concerts(p_concerts jsonb)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_c jsonb;
  v_artist text;
  v_venue text;
  v_new boolean;
  v_inserted int := 0;
  v_updated int := 0;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if jsonb_typeof(p_concerts) <> 'array' then raise exception 'invalid_concerts: expected an array'; end if;
  if jsonb_array_length(p_concerts) > 100 then raise exception 'invalid_concerts: at most 100 per call'; end if;

  -- One row at a time, so the same show twice in one call is just an update (no "affect row a second time" error).
  for v_c in select e from jsonb_array_elements(p_concerts) e loop
    v_artist := btrim(v_c->>'artist');
    v_venue := btrim(v_c->>'venue');
    if coalesce(v_artist, '') = '' or coalesce(v_venue, '') = '' or v_c->>'show_date' is null then
      raise exception 'invalid_concert: artist, venue and show_date are required';
    end if;

    insert into concerts as c (artist, venue, city, show_date, show_time, genre, why_fit, source, recommended, skip_reason, songs)
    values (
      v_artist, v_venue,
      coalesce(nullif(btrim(v_c->>'city'), ''), 'Birmingham, AL'),
      (v_c->>'show_date')::date,
      (v_c->>'show_time')::time,
      nullif(btrim(v_c->>'genre'), ''),
      nullif(btrim(v_c->>'why_fit'), ''),
      nullif(btrim(v_c->>'source'), ''),
      coalesce((v_c->>'recommended')::boolean, false),
      nullif(btrim(v_c->>'skip_reason'), ''),
      concerts_merge_songs('[]'::jsonb, v_c->'songs'))
    on conflict (user_id, artist, venue, show_date) do update set
      city        = case when v_c ? 'city'        then excluded.city        else c.city end,
      show_time   = case when v_c ? 'show_time'   then excluded.show_time   else c.show_time end,
      genre       = case when v_c ? 'genre'       then excluded.genre       else c.genre end,
      why_fit     = case when v_c ? 'why_fit'     then excluded.why_fit     else c.why_fit end,
      source      = case when v_c ? 'source'      then excluded.source      else c.source end,
      recommended = case when v_c ? 'recommended' then excluded.recommended else c.recommended end,
      skip_reason = case when v_c ? 'skip_reason' then excluded.skip_reason else c.skip_reason end,
      songs       = case when v_c ? 'songs'       then concerts_merge_songs(c.songs, v_c->'songs') else c.songs end
    returning (xmax = 0) into v_new;

    if v_new then v_inserted := v_inserted + 1; else v_updated := v_updated + 1; end if;
  end loop;

  return jsonb_build_object('inserted', v_inserted, 'updated', v_updated);
end;
$$;

-- list_concert_decisions: shows the user said yes or no to, newest decision first (since = a local date).
create or replace function public.ai_list_concert_decisions(p_since date default null)
returns jsonb
language sql
stable
security invoker
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'artist', artist, 'venue', venue, 'show_date', show_date, 'decision', decision, 'decided_at', decided_at)
           order by decided_at desc), '[]'::jsonb)
  from (
    select artist, venue, show_date, decision, decided_at
      from concerts
     where decision <> 'pending'
       and (p_since is null or (decided_at at time zone ai_tz())::date >= p_since)
     order by decided_at desc
     limit 500
  ) d;
$$;

-- list_concerts: for the in-app assistant ("any concerts this weekend?"). Default: from today (local), any decision.
create or replace function public.ai_list_concerts(p_from date default null, p_to date default null, p_decision text default 'all')
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_from date := coalesce(p_from, (now() at time zone ai_tz())::date);
  v_decision text := coalesce(p_decision, 'all');
begin
  if v_decision not in ('pending', 'yes', 'no', 'all') then raise exception 'invalid_decision: %', v_decision; end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', id, 'artist', artist, 'venue', venue, 'city', city, 'show_date', show_date,
             'show_time', to_char(show_time, 'HH24:MI'), 'genre', genre, 'why_fit', why_fit,
             'recommended', recommended, 'skip_reason', skip_reason, 'decision', decision,
             'songs', (select coalesce(jsonb_agg(s->>'title'), '[]'::jsonb) from jsonb_array_elements(songs) s))
             order by show_date, show_time nulls last, artist), '[]'::jsonb)
    from (
      select * from concerts
       where show_date >= v_from
         and (p_to is null or show_date <= p_to)
         and (v_decision = 'all' or decision = v_decision)
       order by show_date, show_time nulls last, artist
       limit 100
    ) c
  );
end;
$$;

do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('concerts_merge_songs', 'ai_add_concerts', 'ai_list_concert_decisions', 'ai_list_concerts')
  loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end;
$$;
