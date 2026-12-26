# Leaderboards & Competitive Integrity — song.money Rhythm

> **Phase 4.** The authoritative reference for how a ranked score is produced,
> bound, deduped, validated and moderated. The scoring **model** (windows,
> weights, accuracy/combo split, grades) is canonical in `docs/SCORING.md`; this
> document is canonical for the **server recompute, session binding, anti-abuse,
> and moderation visibility** that sit around it (SPEC §16).

The one rule everything else serves: **the leaderboard score is the score the
server recomputes from the submitted input events, replayed against the published
chart. The client-claimed score is never trusted for ranking.** We do not claim
client gameplay is fully cheat-proof — we make the ranked number reproducible and
independently verifiable, and keep normal play responsive (no per-note network).

---

## 1. The ranked pipeline

```
open session  →  play (offline)  →  submit events  →  recompute  →  rank / flag
  /sessions                           /scores          recompute()   leaderboard_entries
```

1. **Open a ranked session** (`POST /sessions`, authenticated). The server pins
   the attempt to one `(user, song, difficulty, chart_version)` and the exact
   published `chart_id`.
2. **Play** — gameplay needs no connectivity once the song + chart are cached
   (SPEC §20). The client records every tap as a compact `InputEvent`.
3. **Submit** (`POST /scores`) the `session_id` + the tap log + the client's own
   score (for comparison only).
4. **Recompute** — the server replays the taps against the pinned chart and
   stores the authoritative result.
5. **Rank or flag** — a clean result is accepted and ranked; a suspicious one is
   recorded but hidden pending moderation.

---

## 2. Session binding (`sessions` module)

A ranked session is bound at open time (SPEC §16):

- **Song & difficulty binding** — the session names the song and difficulty.
- **Chart-version binding** — the server resolves the **current published chart**
  for `(song, difficulty)` and rejects the start with `409 conflict` when the
  client's `chart_version` is not the current one. A player is never scored
  against a version they did not play; a stale client must refresh the catalog.
- **Pinned chart** — the resolved `chart_id` is stored on the session; the client
  never supplies it. The response echoes `chart_content_hash`, `note_count` and
  `max_score` so the client can assert its cached chart matches byte-for-byte.
- Ranked play is only allowed on **published, non-suspended** songs.

The session id is the join key for the single allowed submission.

---

## 3. The server recompute (`scores/recompute.ts`) — CANONICAL

Signature (every build agent depends on this exact shape):

```ts
recompute(chart: Chart, difficulty: Difficulty, input_events: InputEvent[])
  -> { score, accuracy, combo, max_combo, grade, judgments, suspicious_reasons[] }
```

It is a **pure** function (no IO) implementing `docs/SCORING.md` exactly, so it
agrees point-for-point with the Godot `ScoreKeeper` and `Judge`. It is the single
source of truth for a ranked score.

### 3.1 Constants (mirror `docs/SCORING.md` and the Godot engine)

| Thing | Value |
|---|---|
| Windows (±ms) | Perfect ≤ 25, Great ≤ 55, Good ≤ 95; Miss if unhit past `t_ms + 140` |
| Acceptance window | 95 ms (a tap outside consumes no note) |
| Weights | Perfect 1.0, Great 0.8, Good 0.5, Miss 0.0 |
| Score | `round(max_score · (0.9·acc_component + 0.1·combo_component))` |
| `acc_component` | `Σ weight / N` |
| `combo_component` | `Σ (run_length²) / N²` |
| Grades (final accuracy) | S ≥ .95, A ≥ .90, B ≥ .80, C ≥ .70, else D |

`N = chart.note_count`; `max_score` is the per-chart ceiling (1,000,000 for any
non-empty chart). `accuracy` is `Σ weight / judged` (0..1); at completion every
note is judged so it equals `acc_component`.

### 3.2 Matching rules (mirror `Judge` exactly)

This is the subtle part — the recompute must produce the **same ordered judgment
stream** the client's `ScoreKeeper` observed, or the combo term diverges.

1. **Per lane, ascending `t_ms`.** Notes are matched within their own lane; the
   chart's global ascending order gives each lane an ascending subsequence.
2. **Process taps in ascending `t_ms`** (the order a player produces them). The
   recompute sorts `input_events` by `t_ms` (stable) before replay, so submission
   order does not matter (determinism).
3. **Nearest-note consumption.** A tap consumes the not-yet-finalized note in its
   lane with the **smallest absolute timing error** within the ±95 ms acceptance
   window. Ties go to the **earlier** note (matching `Judge`'s strict
   `err < best_err` ascending scan). The judgment is `judge(delta)` (Perfect/
   Great/Good). A tap with no note in range consumes nothing.
4. **Auto-miss.** Any note never consumed is a **Miss**.
5. **Resolution-time ordering.** The judged notes are folded in the order the
   live engine saw them: a **hit resolves at its tap time**, a **miss resolves at
   `note.t_ms + 140`**. Sort by `(resolution_ms, note_index)` and fold. Because
   the acceptance window (95) is inside the miss window (140), a note that gets
   hit always resolves before it would have missed, so this order faithfully
   reproduces the interleaving of hits and misses the ScoreKeeper applied.

> **Shared invariant.** The Godot gameplay agent and the scores build agent MUST
> keep a shared replay-order fixture so the client's live apply order and this
> server order never drift. The fold math is already locked by
> `recompute.test.ts` against hand-computed ScoreKeeper values.

### 3.3 Score fold

Deterministic fold over the ordered stream (identical to `ScoreKeeper.apply`):
non-miss → `acc_sum += weight`, `combo++`, track `max_combo`; miss →
`sum_sq_completed += combo²`, `combo = 0`. Then
`sum_sq = sum_sq_completed + combo²` and the score formula above. Rounding is
nearest (ties toward +∞ for the non-negative values here) — identical to GDScript
`round()` for positive values.

---

## 4. Duplicate-submission prevention (dedupe)

- **One submission per session** — `score_submissions.session_id` is UNIQUE (the
  DB backstop). `POST /scores` is **idempotent**: a second submit for the same
  session returns the already-recorded result rather than double-counting.
- A session that is not `open` and has no submission is a `409 conflict`.
- The atomic commit (insert submission, upsert the best `leaderboard_entries`
  row, flip the session to `submitted`, compute rank) must be ONE transaction so
  a crash never leaves a half-recorded best — see §8.

---

## 5. Impossible-timing detection & anti-abuse

Derivable from `(chart, events)` inside `recompute` (`detectSuspicious`):

| Reason | Rule |
|---|---|
| `input_out_of_bounds` | a tap earlier than `-2000 ms` or later than `audio_duration_ms + 2000 ms` |
| `superhuman_tap_rate` | two taps in the **same lane** closer than `20 ms` |
| `input_flood` | more than `note_count · 4 + 64` taps (spam) |
| `impossible_accuracy` | more hit-judged notes than `note_count` |

Determined at the service layer (needs state beyond `(chart, events)`):

| Reason | Rule |
|---|---|
| `score_mismatch` | the client-reported score diverges from the recompute beyond tolerance: gap `> max(1000, 2% · server_score)`. The two models are identical, so legitimate drift is ~0; this catches tampering / version skew. |
| `rate_limited` | the user exceeded the configured submission rate (recorded, not silently dropped) |

Any reason fired ⇒ `outcome = flagged`; otherwise `accepted`.

### Rate limiting (config, not constants)

- **Session creation** and **score submission** are rate-limited per user over a
  rolling window. Limits are **configuration** (env-driven), not hard-coded, and
  fail-closed defaults are modest. A submission over the limit is still recorded
  with a `rate_limited` flag (hidden from rankings) rather than dropped, so abuse
  is visible to moderators. The rate-limit store seam is wired by the build agent.

---

## 6. Moderation visibility

- A ranked entry is shown only when its best submission is **accepted and not
  flagged**. `leaderboards.rankableRows` drops any entry whose best submission has
  `score_submissions.flagged = true`, so flagged/removed scores vanish from every
  ranking (global, per-song, per-difficulty) and from player best-entry lists and
  shareable result cards.
- Admin moderation (`POST /leaderboards/moderation`, admin-gated): `flag` and
  `remove` set `flagged = true` (hidden); `unflag` and `restore` set it false
  (visible). The decision is the pure `flaggedAfter`.
- Shareable results (`GET /scores/:id/share`) 404 when flagged or when the song
  is no longer published.

---

## 7. What stays responsive / cheap (SPEC §16, §20)

- **No per-note network.** The only network touchpoints are: open session (once),
  submit at the end (once), and optional reads. Gameplay runs fully offline once
  the song + chart are cached.
- **Small payloads.** An `InputEvent` is two integers (`lane`, `t_ms`); a whole
  song's tap log is a few KB, capped at `MAX_INPUT_EVENTS`.
- **Bounded reads.** Leaderboard scans are capped (`LEADERBOARD_CAP`) and batched
  one query per related table.

---

## 8. rootLevelNeeds (cross-cutting — not owned by this delivery)

These require a **migration** (owned by the database/auth agent) or another
subsystem, and are the boundary of the Phase-4 backend foundation:

1. **`submit_score` RPC + transaction** — an atomic Postgres function that inserts
   `score_submissions` (unique `session_id`), upserts the best
   `leaderboard_entries` row, flips `gameplay_sessions.status` to `submitted`, and
   returns the 1-based chart rank + `personal_best`. The `scores.commitSubmission`
   store seam calls it; it throws until the migration lands (mirrors the economy
   spends in `0006_economy_rpcs.sql`).
2. **Leaderboard-moderation audit** — a new `moderation_actions.action` value
   (`hide_leaderboard_entry` / `restore`) so admin flag/remove/restore writes a
   durable audit row. The visibility flip works today via
   `score_submissions.flagged`; only the audit row waits on the enum.
3. **Rate-limit store** — a shared, config-driven per-user rate limiter
   (window + limits in config). The `sessions`/`scores` services have the hook;
   the store is cross-cutting.
4. **Precomputed ranking/engagement aggregate** — for a large catalog, a
   materialized per-chart ranking + engagement aggregate (also wanted by the
   catalog trending sort) replaces the in-memory cap. Refreshed by the gameplay
   subsystem.
5. **Public leaderboard website** (`apps/leaderboards`, Next.js) — a separate
   surface (SPEC §2C) that consumes these endpoints; owned by the
   public-leaderboards build agent. Optional raw input-event retention for
   moderator re-audit is also a migration if ever required (SPEC §20 keeps it off
   by default).
