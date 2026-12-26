# `scores` module (SPEC §16, Phase 4)

Server-authoritative **score submission** and the public **shareable result** —
the second half of competitive integrity. The ranked score is the value this
module recomputes from the submitted input events; the client's numbers are only
compared, never trusted (SPEC §16).

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| POST | `/scores` | required | Submit a session's result; returns the authoritative recomputed score |
| GET | `/scores/:id/share` | public | Shareable result card (accepted, published only; flagged → 404) |

Shapes: `ScoreSubmission`, `InputEvent`, `ClientReportedScore`, `SubmissionResult`,
`ScoreRecomputeResult`, `ShareableResult` (`@songmoney/contracts`).

## The canonical recompute (`recompute.ts`)

`recompute(chart, difficulty, input_events) → { score, accuracy, combo, max_combo,
grade, judgments, suspicious_reasons[] }` is the **single source of truth** for a
ranked score. It is a PURE function implementing `docs/SCORING.md` exactly, so it
agrees point-for-point with the Godot `ScoreKeeper`/`Judge`:

- windows 25 / 55 / 95 / 140 ms; weights Perfect 1.0 / Great 0.8 / Good 0.5 / Miss 0.0;
- `score = round(max_score · (0.9·acc + 0.1·combo))`, `acc = Σweight/N`,
  `combo = Σ(run_len²)/N²`;
- grades S ≥ .95, A ≥ .90, B ≥ .80, C ≥ .70, else D.

Taps are matched to notes with the same nearest-note / acceptance-window rules as
`Judge`, then folded in **resolution-time order** (hit at tap time, miss at
`t_ms + 140`) — the order the live ScoreKeeper observed. See `docs/LEADERBOARDS.md`.

## Flow (`service.ts`)

1. Load the session; assert ownership (`getAuth`) — the service-role client
   bypasses RLS, so ownership is checked in code (SPEC §16).
2. **Dedupe** — if a submission for the session already exists, return it
   (idempotent); the `score_submissions.session_id` UNIQUE constraint is the DB
   backstop. A non-`open` session with no submission is a `409 conflict`.
3. Load the **published chart** bound to the session from `song_charts.notes`
   (validated against the `Chart` schema) — never the client's chart.
4. `recompute(...)`; then the pure `disposition(...)` (`submission.ts`) adds the
   service-level `score_mismatch` (vs the client claim) and `rate_limited`
   reasons, derives full-combo / perfect-play, and decides `accepted | flagged`.
5. `store.commitSubmission(...)` persists atomically (see boundary below).

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router mounted at `/scores`. |
| `recompute.ts` | PURE canonical recompute (windows/weights/grades/matching/scoring/suspicious). |
| `submission.ts` | PURE disposition (flags, score-mismatch, accepted/flagged, pct conversion). |
| `service.ts` | Orchestration: session → dedupe → load chart → recompute → commit. |
| `store.ts` | `ScoreStore` seam + Supabase impl (chart load, dedupe read, share read, commit). |

## Rate limiting (implemented)

`service.submitScore` consumes a per-user submission budget (the limiter in
`../sessions/rate-limit.ts`, config via `SCORE_SUBMISSION_RATE_LIMIT` /
`SCORE_SUBMISSION_RATE_WINDOW_MS`) for genuinely-new submissions only (AFTER
dedupe, so a retried re-POST never spends budget). Over-limit submissions are
**not dropped**: they are recorded with the `rate_limited` flag (hidden from
rankings) so the recompute + abuse signal stay auditable — the deliberate
asymmetry with session creation, which hard-rejects (429).

## The atomic commit (`store.commitSubmission`)

Inserting `score_submissions` (UNIQUE `session_id`), upserting the best-per-
`(chart,user)` `leaderboard_entries` row, flipping the session to `submitted`,
and computing the 1-based rank is ONE transaction with a uniqueness race, so like
the economy spends it is a SECURITY DEFINER Postgres function, `submit_score`,
invoked via `db().rpc(...)`. The store wires the call to the documented RPC
contract (args + returned `{ submission_id, created_at, rank, personal_best }`)
and surfaces a clear rootLevelNeed error if the function is not yet present.

## Scope / left to build agents

- **`submit_score` RPC migration** — the Postgres function itself is a
  cross-cutting migration owned by the DB agent (**rootLevelNeed #1**,
  `docs/LEADERBOARDS.md` §8.1). The store calls it; `commitSubmission` reports a
  clear "migration not applied" error until it lands. Flagged results are
  recorded but never improve a ranking row.
- **Shared rate-limit store** — the default limiter is in-process; a
  multi-instance deployment needs a shared durable store (rootLevelNeed #3).
- Raw input-event retention for later re-audit is intentionally NOT persisted
  (SPEC §20 "keep it small"); the result is recomputed in-request. Optional
  retention is a rootLevelNeed if moderators later need to replay.

Tests: `recompute.test.ts` (windows, weights, combo sum-of-squares, ordering,
determinism, suspicious heuristics — locks agreement with the ScoreKeeper),
`submission.test.ts` (flags, mismatch tolerance, disposition),
`service.test.ts` (authoritative override of a tampered score, dedupe, impossible
timing flag, rate-limit flag, best-score upsert + rank, flagged-result hiding).
