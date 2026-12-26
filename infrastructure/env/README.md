# infrastructure/env/ — production & staging environment templates (Phase 7)

**Status: TEMPLATES (placeholders only).** Stood up by the Phase-7 OPS scaffold.
Owned by the **Ops / DevX agent**. These are `.env.*.example` templates for the
owner-provided (SPEC §25) deployment targets. They contain **no secrets** — every
real value is a `__FILL_ME__` / `{{PLACEHOLDER}}` the owner fills on their own
infra and never commits.

> Local development is unchanged and separate: use
> [`../env.local.example`](../env.local.example) → `infrastructure/.env.local`
> (see `docs/LOCAL_DEV.md`). The root [`../../.env.example`](../../.env.example)
> remains the authoritative variable *catalogue*; these files group the catalogue
> by **deployment target** and add hosting + Apple-specific keys.

## Files

> Named without a leading dot (`env.*.example`, matching the existing
> `../env.local.example`) so they are **committable templates** — the repo's
> `.gitignore` ignores `.env.*`, which would otherwise swallow a dotted
> `.env.production.example`. The owner copies one to a real `.env` (ignored) and
> fills it.

| File | For | Owner |
|---|---|---|
| `env.production.example` | production API + chart-worker + websites | Ops agent + owner |
| `env.staging.example` | staging mirror of production | Ops agent + owner |
| `env.apple.example` | Apple / StoreKit server-side verification + IAP product ids | Payments agent + owner |

## How these are used (GATED — owner infra)

1. Copy the relevant template to the deploy target's secret store (e.g. hosting
   provider env vars, a `.env` **never committed**). `.gitignore` already ignores
   `.env` and `*.env`.
2. Fill every `__FILL_ME__` with the owner's real Supabase / R2 / hosting / Apple
   values.
3. Apply DB migrations `0001..0010` to the production Supabase project
   (`scripts/_lib.sh::apply_schema`) — **GATED**.

## ⚠️ Spotify / SoundCloud — NO credentials, EVER (SPEC §13)

There is deliberately **no** `SPOTIFY_*` or `SOUNDCLOUD_*` variable in any
template, local or production. Spotify/SoundCloud integration is **pasted public
links + keyless oEmbed only** and must never require an API key, OAuth client,
access token, or developer credential — including in production. If any future
template adds such a variable, that is a spec violation (SPEC §13). The only
related flag is `EXTERNAL_LINK_OEMBED` (keyless oEmbed on/off), which needs no
credentials.

## Secret-handling rules (SPEC §25, project hard rules)
- Never commit a filled `.env`, a service-role key, an R2 secret, or any Apple
  private key (`.p8`). Templates carry placeholders only.
- `SUPABASE_SERVICE_ROLE_KEY` and `INTERNAL_API_KEY` are **server-only**.
- Rotate anything ever pasted into a shell or CI log.
