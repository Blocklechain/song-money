-- song.money music factory — catalog schema (spec Phase 10).
-- Apply with the Supabase SQL editor or `supabase db push`. The generated AI
-- catalog is kept DISTINCT from artist/campaign/user uploads via music_tracks.source.
-- Reads are public (anon) for catalog + charts; all writes require the service role
-- (the factory's SUPABASE_SERVICE_ROLE_KEY) — never the game client.

-- ---------------------------------------------------------------------------
-- reference: genres + subgenres (mirrors config/genres.yaml)
-- ---------------------------------------------------------------------------
create table if not exists public.genres (
    id          text primary key,              -- e.g. "house"
    "group"     text,
    display     text,
    bpm_min     int,
    bpm_max     int,
    created_at  timestamptz not null default now()
);

create table if not exists public.subgenres (
    id          bigint generated always as identity primary key,
    genre_id    text not null references public.genres(id) on delete cascade,
    name        text not null,
    unique (genre_id, name)
);

-- ---------------------------------------------------------------------------
-- the catalog
-- ---------------------------------------------------------------------------
create table if not exists public.music_tracks (
    id                uuid primary key,
    source            text not null default 'ai_factory',   -- ai_factory | artist | campaign | user
    artist            text not null default 'Song.money Originals',
    title             text not null,
    genre             text,
    subgenre          text,
    target_bpm        int,
    measured_bpm      double precision,
    musical_key       text,
    duration_ms       int,
    complexity        double precision,
    algorithm_version text,
    audio_url         text,
    preview_url       text,
    metadata_url      text,
    object_keys       jsonb,
    is_ai_generated   boolean not null default true,
    model_name        text,
    model_version     text,
    generated_at      timestamptz,
    created_at        timestamptz not null default now()
);
create index if not exists ix_tracks_genre  on public.music_tracks(genre);
create index if not exists ix_tracks_source on public.music_tracks(source);
create index if not exists ix_tracks_cx     on public.music_tracks(complexity);

-- provenance / rights (kept separate so licensing is auditable)
create table if not exists public.music_rights (
    track_id       uuid primary key references public.music_tracks(id) on delete cascade,
    rights_status  text not null default 'ai_generated',
    rights_note    text,
    display_artist text not null default 'Song.money Originals',
    ai_disclosed   boolean not null default true,
    created_at     timestamptz not null default now()
);

-- charts: one row per (track, difficulty); the chart JSON is the game-ready chart
create table if not exists public.track_charts (
    id            bigint generated always as identity primary key,
    track_id      uuid not null references public.music_tracks(id) on delete cascade,
    difficulty    text not null,                 -- easy | medium | hard
    chart_version text,
    note_count    int,
    chart         jsonb not null,
    created_at    timestamptz not null default now(),
    unique (track_id, difficulty)
);

-- ---------------------------------------------------------------------------
-- boards (Monopoly-GO-style 1,000-board assignment, spec Phase 11)
-- ---------------------------------------------------------------------------
create table if not exists public.game_boards (
    board_index int primary key,                 -- 1..1000
    name        text,
    genre       text,
    created_at  timestamptz not null default now()
);

create table if not exists public.board_tracks (
    board_index int  not null references public.game_boards(board_index) on delete cascade,
    slot        int  not null,                   -- 0..tracks_per_board-1
    track_id    uuid not null references public.music_tracks(id),
    primary key (board_index, slot),
    unique (track_id)                            -- a track is used on at most one board
);

-- ---------------------------------------------------------------------------
-- operational mirrors (optional: for a server-side dashboard)
-- ---------------------------------------------------------------------------
create table if not exists public.generation_jobs (
    track_id    uuid primary key,
    state       text not null,
    genre       text,
    attempts    int,
    error       text,
    updated_at  timestamptz not null default now()
);

create table if not exists public.track_reviews (
    track_id    uuid primary key references public.music_tracks(id) on delete cascade,
    decision    text not null,                   -- approved | rejected
    reviewer    text,
    note        text,
    created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- RLS: public read of catalog + charts; writes only via service role
-- ---------------------------------------------------------------------------
alter table public.music_tracks enable row level security;
alter table public.track_charts enable row level security;
alter table public.music_rights enable row level security;
alter table public.game_boards  enable row level security;
alter table public.board_tracks enable row level security;

do $$
begin
    if not exists (select 1 from pg_policies where tablename='music_tracks' and policyname='public read tracks') then
        create policy "public read tracks" on public.music_tracks for select using (true);
    end if;
    if not exists (select 1 from pg_policies where tablename='track_charts' and policyname='public read charts') then
        create policy "public read charts" on public.track_charts for select using (true);
    end if;
    if not exists (select 1 from pg_policies where tablename='music_rights' and policyname='public read rights') then
        create policy "public read rights" on public.music_rights for select using (true);
    end if;
    if not exists (select 1 from pg_policies where tablename='game_boards' and policyname='public read boards') then
        create policy "public read boards" on public.game_boards for select using (true);
    end if;
    if not exists (select 1 from pg_policies where tablename='board_tracks' and policyname='public read board_tracks') then
        create policy "public read board_tracks" on public.board_tracks for select using (true);
    end if;
end $$;
-- NOTE: no INSERT/UPDATE policies → anon/auth cannot write; the service-role key
-- bypasses RLS, so only the factory can register. Tighten reads later if needed.
