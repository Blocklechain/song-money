# infrastructure/ — local dev + ops (Phase 1)

Reproducible local backing services and the dev adapters that let the whole
Phase-1 stack run **without any cloud account or production credential**
(SPEC §24). The authoritative, step-by-step startup guide is
[`docs/LOCAL_DEV.md`](../docs/LOCAL_DEV.md); this file explains what lives here.

## Contents

| Path | What it is |
|---|---|
| `docker-compose.yml` | Production-like local stack: **Postgres 16** + **MinIO** (S3-compatible R2 stand-in) + a one-shot bucket creator. Preferred when Docker is running. |
| `supabase/00_dev_auth_shim.sql` | **Dev shim.** Creates the `auth` schema, `auth.users`, `auth.uid()/jwt()/role()`, and the `anon`/`authenticated`/`service_role` roles that Supabase provides in prod, so the canonical `supabase/migrations/*.sql` apply unchanged on a plain local Postgres. Never applied to a real Supabase project. |
| `storage/local_r2_adapter.py` | **Dev adapter.** Filesystem object store standing in for Cloudflare R2 when Docker/MinIO is unavailable. Logs `adapter=local-fs` on every use. |
| `env.local.example` | Working local env values (copy to `.env.local`). Dev-only, not secrets. |

## Two supported backends

1. **Docker stack (preferred, production-like).** `docker compose -f
   infrastructure/docker-compose.yml up -d` starts Postgres and MinIO. The API
   and chart-worker talk to MinIO with the *same S3 API* they use against real
   R2 — only `R2_ENDPOINT`/credentials differ. Set `R2_MODE=minio`.

2. **No-Docker path.** A local Homebrew Postgres (`brew install postgresql@16`)
   plus the filesystem R2 adapter (`R2_MODE=local-fs`). This is the path the
   scripts fall back to automatically when the Docker daemon is not reachable.

Both are driven by `scripts/setup.sh`, which is idempotent and picks the backend
from your `.env.local`.

## Dev adapter policy (SPEC §24)

Adapters stand in for **external infrastructure** (Supabase Auth gateway,
Cloudflare R2) that cannot run locally — never for product behaviour. They are
loudly labelled (`adapter=local-fs`, the shim's banner) and documented, so mock
functionality is never silently substituted for production functionality. Audio
transcoding and chart generation are **always the real worker** — there is no
"dev chart generator".
