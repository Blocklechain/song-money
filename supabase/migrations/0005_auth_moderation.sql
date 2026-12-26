-- =============================================================================
-- song.money Rhythm — 0005_auth_moderation.sql
-- Passkeys (WebAuthn) + user-to-user blocking (SPEC §14 auth, §15 moderation).
--
-- Tables required by services/api/src/modules/auth (passkey ceremonies) and
-- services/api/src/modules/moderation (user_blocks). The API uses the
-- service-role key (BYPASSRLS) and asserts ownership in code; RLS here is the
-- backstop for any anon/authenticated-key access, in the style of 0002_rls.sql.
--
-- Idempotent: `create table if not exists`, `create index if not exists`, and
-- every policy is dropped-then-created. Not needed for the chart-generation
-- acceptance path, but required for the auth + moderation HTTP surfaces.
-- =============================================================================

-- --- WebAuthn credentials (stored passkeys) — SPEC §14 ----------------------
create table if not exists public.webauthn_credentials (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.profiles (id) on delete cascade,
  credential_id text not null unique,          -- base64url
  public_key    text not null,                 -- base64url COSE key
  counter       bigint not null default 0,
  device_type   text not null check (device_type in ('singleDevice','multiDevice')),
  backed_up     boolean not null default false,
  transports    text[],
  label         text check (label is null or char_length(label) <= 60),
  created_at    timestamptz not null default now(),
  last_used_at  timestamptz
);
create index if not exists webauthn_credentials_user_idx
  on public.webauthn_credentials (user_id);

-- --- WebAuthn single-use ceremony challenges — SPEC §14 ---------------------
create table if not exists public.webauthn_challenges (
  id            uuid primary key,              -- ceremony id
  user_id       uuid references public.profiles (id) on delete cascade,
  challenge     text not null,
  ceremony_type text not null check (ceremony_type in ('registration','authentication')),
  expires_at    timestamptz not null,
  created_at    timestamptz not null default now()
);
create index if not exists webauthn_challenges_expires_idx
  on public.webauthn_challenges (expires_at);

-- --- user_blocks (user-to-user blocking) — SPEC §15 -------------------------
create table if not exists public.user_blocks (
  id         uuid primary key default gen_random_uuid(),
  blocker_id uuid not null references public.profiles (id) on delete cascade,
  blocked_id uuid not null references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint user_blocks_no_self check (blocker_id <> blocked_id),
  constraint user_blocks_pair_uq unique (blocker_id, blocked_id)
);
create index if not exists user_blocks_blocker_idx on public.user_blocks (blocker_id);
create index if not exists user_blocks_blocked_idx on public.user_blocks (blocked_id);

-- --- RLS --------------------------------------------------------------------
-- Enable on all three (idempotent). The API (service-role) bypasses RLS.
alter table public.webauthn_credentials enable row level security;
alter table public.webauthn_challenges  enable row level security;
alter table public.user_blocks          enable row level security;

-- Passkey material is service-only: RLS on, NO anon/authenticated policy, so
-- only the service-role (bypass) can touch it — reachable solely through the
-- auth module (matches 0002_rls.sql "service-only" intent).

-- user_blocks: the owner (blocker) may read/create/delete their own blocks.
drop policy if exists user_blocks_owner_read on public.user_blocks;
create policy user_blocks_owner_read on public.user_blocks
  for select to authenticated using (blocker_id = auth.uid());
drop policy if exists user_blocks_owner_insert on public.user_blocks;
create policy user_blocks_owner_insert on public.user_blocks
  for insert to authenticated with check (blocker_id = auth.uid());
drop policy if exists user_blocks_owner_delete on public.user_blocks;
create policy user_blocks_owner_delete on public.user_blocks
  for delete to authenticated using (blocker_id = auth.uid());
