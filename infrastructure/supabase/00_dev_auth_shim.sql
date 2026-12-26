-- =============================================================================
-- LOCAL DEV SHIM — Supabase `auth` schema stand-in  (devx; SPEC §24 dev adapter)
-- =============================================================================
-- Production uses Supabase, which PROVIDES the `auth` schema, `auth.users`,
-- the `auth.uid()` / `auth.jwt()` / `auth.role()` helpers, and the
-- `anon` / `authenticated` / `service_role` database roles. A plain local
-- Postgres (e.g. Homebrew, or the docker-compose db in this folder) does NOT
-- have them, so the real migrations in `supabase/migrations/*.sql` cannot apply.
--
-- This file stands up a MINIMAL, CLEARLY-LABELLED development stand-in for those
-- objects so the canonical migrations run unchanged against a plain Postgres for
-- local development and automated tests.
--
--   * It is a DEV ADAPTER, not a reimplementation of Supabase Auth. It does not
--     hash passwords, issue JWTs, verify email, or manage sessions — Supabase
--     owns all of that in every real environment (dev-shared, staging, prod).
--   * It is IDEMPOTENT (safe to re-run).
--   * DO NOT apply it to a real Supabase project (the objects already exist and
--     are owned by Supabase). The setup scripts only apply it to a local
--     plain-Postgres dev/test database.
--
-- `auth.uid()` resolves the current user from the standard Supabase GUCs
-- (`request.jwt.claim.sub` / `request.jwt.claims`). The API runs with the
-- service-role key and BYPASSRLS, so it never depends on this value; it exists
-- only so the RLS policies (0002_rls.sql) can be created and exercised locally.
-- =============================================================================

-- --- Roles (NOLOGIN; Supabase creates these) --------------------------------
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then
    create role authenticated nologin noinherit;
  end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then
    create role service_role nologin noinherit bypassrls;
  end if;
end;
$$;

-- --- auth schema + minimal users table --------------------------------------
create schema if not exists auth;

create table if not exists auth.users (
  id         uuid primary key default gen_random_uuid(),
  email      text,
  created_at timestamptz not null default now()
);

-- Let the app roles reference the schema (RLS policies + FKs resolve here).
grant usage on schema auth to anon, authenticated, service_role;
grant select on auth.users to anon, authenticated, service_role;

-- --- auth.uid(): current user id from the Supabase request GUCs -------------
-- Reads `request.jwt.claim.sub` (legacy GUC form) or the `sub` field of the
-- `request.jwt.claims` JSON GUC. Returns NULL when unset (e.g. service-role /
-- no session), exactly like Supabase.
create or replace function auth.uid()
returns uuid
language plpgsql
stable
as $$
declare
  v_sub text;
begin
  begin
    v_sub := current_setting('request.jwt.claim.sub', true);
  exception when others then
    v_sub := null;
  end;
  if v_sub is null or v_sub = '' then
    begin
      v_sub := current_setting('request.jwt.claims', true)::jsonb ->> 'sub';
    exception when others then
      v_sub := null;
    end;
  end if;
  if v_sub is null or v_sub = '' then
    return null;
  end if;
  begin
    return v_sub::uuid;
  exception when others then
    return null;
  end;
end;
$$;

-- --- auth.role(): current request role --------------------------------------
create or replace function auth.role()
returns text
language plpgsql
stable
as $$
declare
  v text;
begin
  begin
    v := current_setting('request.jwt.claim.role', true);
  exception when others then
    v := null;
  end;
  return coalesce(v, 'anon');
end;
$$;

-- --- auth.jwt(): the raw claims object --------------------------------------
create or replace function auth.jwt()
returns jsonb
language plpgsql
stable
as $$
declare
  v jsonb;
begin
  begin
    v := current_setting('request.jwt.claims', true)::jsonb;
  exception when others then
    v := null;
  end;
  return coalesce(v, '{}'::jsonb);
end;
$$;
