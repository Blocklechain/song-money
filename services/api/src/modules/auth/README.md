# `auth` module (SPEC §14)

Accounts & authentication for song.money Rhythm, mounted at `/auth` by the
folder auto-loader. One account carries BOTH player and artist capabilities
(the `is_artist` flag flips when an artist profile is created — never a second
account system). Backed by **Supabase Auth** (credentials, sessions, email
verification, recovery) + Postgres (`profiles`, token grants, passkeys).

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/auth/signup` | — | Create account; DB-enforced case-insensitive unique username; free signup grants (SPEC §10) |
| POST | `/auth/signin` | — | Sign in with username **or** email + password |
| POST | `/auth/signout` | bearer | Revoke the current session |
| GET | `/auth/me` | bearer | Current user (`AuthUser`) |
| DELETE | `/auth/me` | bearer | Permanently delete the account (requires `confirm_username`) |
| POST | `/auth/recover` | — | Begin password recovery (no account enumeration) |
| POST | `/auth/verify-email/resend` | — | Re-send the email-verification link |
| POST | `/auth/passkeys/register/options` | bearer | WebAuthn registration options |
| POST | `/auth/passkeys/register/verify` | bearer | Verify + store a new passkey |
| GET | `/auth/passkeys` | bearer | List the caller's passkeys |
| DELETE | `/auth/passkeys/:credentialId` | bearer | Remove a passkey |
| POST | `/auth/passkeys/authenticate/options` | — | Begin passkey sign-in |
| POST | `/auth/passkeys/authenticate/verify` | — | Verify assertion → issue a session |

Request/response shapes reuse `@songmoney/contracts` (`SignupRequest`,
`SigninRequest`, `AuthResponse`, `AuthUser`, `AuthSession`, `MeResponse`,
`SignoutResponse`). Shapes not yet in contracts (recovery, deletion, passkey
ceremonies) live in `dto.ts` and SHOULD be promoted to `@songmoney/contracts`
(this agent may not edit that package — see root needs).

## Authorization helpers (reused by other modules)

`authorization.ts` builds on the shared `requireAuth` middleware:

- `loadProfile(c)` / `getProfile(c)` — load & cache the caller's profile.
- `attachProfile` — middleware form of `loadProfile`.
- `requireArtist` — 403 unless the account has artist capability.
- `requireSelf(c, userId)` / `requireSelfParam(param?)` — account ownership.

```ts
import { requireAuth } from "../../auth-middleware.js";
import { requireArtist, getProfile } from "../auth/authorization.js";
routes.post("/", requireAuth, requireArtist, (c) => { const p = getProfile(c); /* ... */ });
```

## Passkeys (WebAuthn)

Implemented with **`@simplewebauthn/server@13`** — a maintained, production-ready
library. No custom cryptography: option generation, attestation/assertion
verification, and replay-counter checks are all done by the library. This module
only manages the ceremony lifecycle (single-use challenges, credential storage,
counter advancement).

## Configuration (env)

Read via `config.ts` (not the shared `env.ts`, which this agent may not edit).

| Var | Default | Meaning |
|---|---|---|
| `AUTH_BACKEND` | `supabase` | `supabase` (prod) or `memory` (dev adapter; forbidden when `NODE_ENV=production`) |
| `AUTH_SIGNUP_GRANTS` | `true` | Apply the 10 upload / 100 unlock free grants on signup |
| `AUTH_REQUIRE_EMAIL_VERIFICATION` | `false` | If true, new emails start unconfirmed |
| `AUTH_WEBAUTHN_RP_ID` | `localhost` | Relying-party ID (registrable domain) |
| `AUTH_WEBAUTHN_RP_NAME` | `song.money Rhythm` | RP display name |
| `AUTH_WEBAUTHN_ORIGINS` | `API_CORS_ORIGINS` | Comma-separated allowed origins |
| `AUTH_WEBAUTHN_CHALLENGE_TTL_SECONDS` | `300` | Ceremony challenge TTL |

The `memory` backend is a clearly-labeled DEVELOPMENT ADAPTER: it is opt-in, logs
that it is active, refuses to run in production, and faithfully reproduces the
observable production behaviour (duplicate rejection, wrong-password rejection,
exactly-once grants). It is never a silent substitute for Supabase.

## Tests (SPEC §23)

`test/` covers username case-insensitive uniqueness, auth/authorization, signup
grants, account deletion, and a passkey registration **and** authentication
round-trip with a mock authenticator (`test/mock-authenticator.ts`). They run on
the in-memory adapter — no Supabase or network required:

```bash
# from the repo root (vitest is hoisted to the root node_modules)
./node_modules/.bin/vitest run services/api/src/modules/auth
```

## Required root-level changes (this agent may not make them — see delivery)

1. **`services/api/package.json`** — add runtime deps `@simplewebauthn/server`
   (`^13.1.1`) and a `test` script (`vitest run`) + devDep `vitest` (`^2.1.8`).
2. **`supabase/migrations`** — add the passkey tables (DDL below). Everything
   else this module uses (`profiles`, `token_transactions`,
   `free_grant_definitions`, `token_tx_apply()`) already exists in `0001_init`.
3. **`.env.example`** — add the `AUTH_*` vars above.
4. *(optional)* promote the passkey/recovery/deletion DTOs into
   `@songmoney/contracts`.

### Passkey tables (for the migration)

```sql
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
create index if not exists webauthn_credentials_user_idx on public.webauthn_credentials (user_id);

create table if not exists public.webauthn_challenges (
  id            uuid primary key,              -- ceremony id
  user_id       uuid references public.profiles (id) on delete cascade,
  challenge     text not null,
  ceremony_type text not null check (ceremony_type in ('registration','authentication')),
  expires_at    timestamptz not null,
  created_at    timestamptz not null default now()
);
create index if not exists webauthn_challenges_expires_idx on public.webauthn_challenges (expires_at);
-- RLS: enable on both; service-role (API) bypasses. No anon/auth-key policies
-- are granted — passkey material is reachable only through this module.
```
