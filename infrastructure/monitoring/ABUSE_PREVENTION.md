# Abuse-prevention review — song.money Rhythm API

SPEC §16 (anti-abuse) · §14 (accounts) · §18 (processing). A review of the rate
limiting + abuse surfaces as they stand, what is already hardened, and the
concrete gaps + recommendations. Where a fix lands in a module this agent does
not own, it is flagged as a **rootLevelNeed** for the integration lead rather
than edited here (folder discipline).

## The existing limiter (what's good)

`services/api/src/modules/sessions/rate-limit.ts` + the
`rate_limit_consume(p_key, p_limit, p_window_ms)` SECURITY DEFINER RPC over
`rate_limit_counters` (migration `0007_leaderboards.sql`):

- **Durable + cross-instance.** The window + count live in one Postgres row,
  locked `for update`, with the DB's `clock_timestamp()` as the single
  authoritative clock. Caps therefore hold across every API instance and across
  restarts — not per-process (closes the single-instance-bypass gap).
- **Config, not constants.** Window + caps come from env
  (`RANKED_SESSION_RATE_LIMIT`=30/min, `SCORE_SUBMISSION_RATE_LIMIT`=60/min),
  fail-closed defaults.
- **Fail-closed on reject.** Over-limit session-open → 429; over-limit score →
  recorded-but-flagged (rank stays null), never improving a ranking.
- **Service-role only.** `rate_limit_consume` is revoked from anon/authenticated.
- **The key is generic.** `rate_limit_consume` takes an *arbitrary* `p_key`, so
  the durable limiter is already a general-purpose fixed window — it is simply
  only *wired* to two surfaces today. No schema change is needed to protect the
  others; see the recommendations.

## Surface-by-surface review

| Surface | Endpoint(s) | Auth | Rate-limited today? | Risk | Recommendation |
|---|---|---|---|---|---|
| Ranked session open | `POST /sessions` | yes | **yes** (30/min/user) | session flooding | Keep. Consider an additional per-(user,chart) sub-limit so one chart can't be farmed. |
| Score submit | `POST /scores` | yes | **yes** (60/min/user) | score flooding, rank manipulation | Keep. The flag-not-improve behaviour is the real guard; the limiter blunts volume. |
| Sign-in / recover | `POST /auth/signin`, `/auth/recover`, `/auth/verify-email/resend`, `/auth/passkeys/authenticate/*` | **no** | **NO** | credential stuffing, user enumeration, email-send abuse | **GAP.** Add an IP-keyed fixed window (e.g. `auth:signin:<ip>` 10/min) + a per-identifier window on signin/recover. rootLevelNeed A. |
| Sign-up | `POST /auth/signup` | no | **NO** | mass fake-account creation | **GAP.** IP-keyed window (`auth:signup:<ip>`) + the existing username-uniqueness + email verification gate. rootLevelNeed A. |
| Song unlock | `POST /unlocks` | yes | **NO** (idempotent) | low — idempotent + token-gated (a replay returns already_unlocked, no charge); spend is atomic | A modest per-user window (`unlock:<user>`) to cap churn is nice-to-have, not critical. rootLevelNeed B. |
| Upload presign | `POST /uploads/presign` | yes | **NO** | presign-URL flooding, storage-cost abuse, quota evasion | **GAP.** Per-user window (`upload:presign:<user>`) + enforce the existing upload quota/size caps server-side before presigning. rootLevelNeed B. |
| Reports | `POST /reports` (reports/moderation) | yes | **NO** | report-spam / brigading of a target | **GAP.** Per-user window (`reports:<user>`, e.g. 20/hr) + dedupe (one open report per (reporter,target)). rootLevelNeed B. |

## Non-rate-limit abuse controls already in place (SPEC §16)
- **Server-authoritative scoring.** The score is *recomputed* server-side
  (`scores/recompute.ts`); the client-reported value is only validated, so a
  forged payload cannot set a rank.
- **One submission per session.** `UNIQUE(session_id)` on `score_submissions`
  aborts a duplicate commit (no half-recorded best) — duplicate-submission guard.
- **Chart-version binding.** A session pins the exact chart (content hash),
  so a score can't be replayed against a different chart.
- **Flag-not-delete on moderation.** Flagged/removed entries are hidden by the
  store, not destroyed — auditable.

## Recommendations (rootLevelNeeds — for the integration lead)

**A. Extend rate limiting to the auth surfaces (highest priority).**
Credential-stuffing + account-farming are the sharpest edges and are currently
unthrottled. The durable limiter already supports this with no migration: call
`rate_limit_consume` with an IP-derived key. This needs a small shared helper
and edits in the `auth` module (not this agent's folder).

**B. Extend to unlock / upload-presign / reports.** Same mechanism, per-user
keys, config-driven caps. Edits in those modules.

**C. Promote the limiter out of `sessions`.** `rate-limit.ts` lives inside the
`sessions` module but is a cross-cutting primitive (the `scores` module already
reaches into it). Lifting it to a shared location (e.g. `services/api/src/rate-limit.ts`
or `@songmoney/shared`) lets every module import it without a sibling-module
dependency. Mechanical move; no behaviour change.

**D. Client IP provenance.** IP-keyed auth limits are only as good as the IP the
API sees. Behind a proxy/CDN, trust a vetted forwarded header from the known
edge only (never a raw client-settable `X-Forwarded-For`). Document the trusted
hop in the deploy env. **GATED** (depends on the production edge/CDN choice).

**E. Observability on the gates.** Emit `rate_limited_total{surface}` and
`score_submissions_flagged_total` through the metrics seam so the alert rules in
`alerts.rules.example.yml` can watch for a flood in progress (currently
commented pending these series).

None of A–E require a schema change: `rate_limit_counters` +
`rate_limit_consume` already generalise. They are API-wiring + a small shared
helper, deliberately left to the owning agents to keep folder discipline.
