# Progression, Achievements & Challenges — song.money Rhythm (Phase 5, SPEC §9)

The authoritative spec for how players earn XP, levels, ranks, stars,
achievements and challenge rewards. Progression is **server-authoritative** and
granted **only on an ACCEPTED ranked submission** (SPEC §9/§16). Nothing here is
ever client-set; a flagged submission earns nothing.

- **No pay-to-win.** XP, stars and ranks come only from gameplay — never
  purchases (SPEC §9/§10). Purchases buy song unlocks and artist publishing, not
  competitive advantage.
- **No gambling / loot boxes.** Challenges are a fixed, inspectable pool chosen
  deterministically from server time; rewards are cosmetic/noncompetitive XP +
  badges.

Contracts: `packages/contracts/src/progression.ts` (domain + pure curve/rank/
star helpers) and `packages/contracts/src/dto/progression.ts` (endpoint DTOs +
the award hook). The level curve, rank thresholds and star rule live in the
contracts package so the Godot client and the server compute identical values.

---

## The award hook (scores → progression)

Progression is awarded at the single point an **accepted** submission is
recorded. The scores subsystem owns `score_submissions`/`submit_score` (Phase 4,
`docs/LEADERBOARDS.md`); this module owns the award. They are joined by a
**documented hook**, not a rewrite:

> **rootLevelNeed (Phase-4 coordination).** After `submit_score` commits an
> **accepted** submission, the scores service calls the progression award hook
> once:
>
> ```ts
> import { awardForAcceptedSubmission } from "../progression/service.js";
> // inside scores/service.ts submitScore(), only when d.outcome === "accepted":
> if (d.outcome === "accepted") {
>   await awardForAcceptedSubmission({
>     submission_id: committed.submission_id,
>     user_id: userId,
>     song_id: session.song_id,
>     artist_id: /* from the chart/song row */,
>     chart_id: session.chart_id,
>     difficulty: session.difficulty,
>     chart_version: chart.chart_version,
>     score: result.score,
>     max_score: chart.max_score,
>     accuracy: result.accuracy,
>     max_combo: result.max_combo,
>     grade: result.grade,
>     full_combo: d.full_combo,
>     perfect_play: d.perfect_play,
>     personal_best: committed.personal_best,
>     created_at: committed.created_at,
>   });
> }
> ```
>
> The award is **idempotent per `submission_id`** (ledger `progression_awards`),
> so the call is safe to retry and safe to fire at-least-once. It MUST NOT be
> called for a flagged submission (`assertAccepted` guards this). The award runs
> AFTER the ranked write so a crash between the two self-heals on retry (the
> submission exists; re-firing the hook is a no-op if already awarded, or awards
> once if not). Keeping it out of the `submit_score` transaction keeps the
> competitive write path lean (SPEC §16 "keep gameplay responsive").

Everything the hook needs is the authoritative, server-recomputed result — no
client number is trusted (SPEC §16).

---

## XP per accepted submission

All amounts are integers (`Math.round`). Tuning constants live in
`services/api/src/modules/progression/award.ts` and are the source of truth.

```
difficulty_base = { easy: 100, medium: 200, hard: 350 }      // skill reward
base            = round( (score / max_score) * difficulty_base[difficulty] )
accuracy_bonus  = round( accuracy * difficulty_base[difficulty] * 0.5 )
full_combo_bonus   = { easy: 40,  medium: 80,  hard: 140 }   // if full_combo
perfect_play_bonus = { easy: 80,  medium: 160, hard: 280 }   // if perfect_play
first_clear_bonus  = 150                                     // first clear of (song,difficulty)
```

**Replay diminishing (anti-farm, SPEC §9 "reward skill + consistency").** A
submission earns **full** XP only when it is a **first clear** of that
(song, difficulty) **or a new personal best**. Any other replay earns a
**diminished** grant and no milestone/first-clear bonuses:

```
if first_clear OR personal_best:   // "full"
  xp = base + accuracy_bonus + full_combo_bonus + perfect_play_bonus
       + first_clear_bonus + achievement_bonus + challenge_bonus
else:                              // "replay"
  xp = round( (base + accuracy_bonus) * 0.15 ) + achievement_bonus + challenge_bonus
```

`achievement_bonus` is the sum of `reward_xp` of achievements this submission
unlocks; `challenge_bonus` is the sum of `reward_xp` of challenges it completes.
Both fold into the same grant so level/rank reflect them immediately. This makes
**discovery** (new songs) and **improvement** (personal bests) the most
rewarding activity and removes the incentive to grind one easy chart.

---

## Level curve

Closed-form and invertible, so client XP bars and server grants never drift
(`packages/contracts/src/progression.ts`):

```
xpToReachLevel(L) = round( 500 * (L - 1) ^ 1.5 )     // level 1 ⇒ 0 XP
levelForXp(xp)    = largest L in [1, 100] with xpToReachLevel(L) <= xp
MAX_LEVEL         = 100
```

`levelForXp` is derived by a monotonic scan over `xpToReachLevel` (the source of
truth), so the two are exact inverses at every threshold with no floating-point
boundary drift. Sample floors: L2 = 500, L10 ≈ 13,500, L50 ≈ 171,500,
L100 ≈ 492,500 XP.

## Rank tiers (SPEC §9 ladder)

Rank is a pure function of level — it moves only when the level does:

| Tier | From level | Tier | From level |
|---|---|---|---|
| `rookie` | 1 | `resonance` | 50 |
| `pulse` | 10 | `harmonic` | 65 |
| `rhythm` | 20 | `virtuoso` | 80 |
| `tempo` | 35 | `legend` | 95 |

`rankTierForLevel(level)` / `rankTierForXp(xp)`.

## Stars (per song × difficulty)

A single chart earns a **0..3 star rating**; the player keeps the **best** rating
ever earned on it, and the total `stars` is the sum of those bests. An accepted
submission is a clear, so the floor is 1. Replaying never inflates the total
(only a better rating raises the per-chart best):

```
starRatingFor(result):
  3  if perfect_play OR grade == 'S'
  2  if full_combo  OR grade in {'A','B'}
  1  otherwise (an accepted clear)

stars_delta = max(0, newRating - priorBestForThisChart)     // 0..3, never negative
```

Stars reward **mastery across the catalog**, complementing XP (consistency) and
ranks (level).

---

## Achievements (SPEC §9)

Catalog + trigger semantics: `services/api/src/modules/achievements/catalog.ts`
(mirrored by the seed in `supabase/migrations/0008_progression_challenges.sql`).
Each definition has an `unlock_kind` measured against the player's state **after**
the award; it unlocks when the measured value ≥ `threshold` and it is not already
held. Unlocks are permanent and grant a one-time cosmetic `reward_xp`.

| Unlock kind | Measured against |
|---|---|
| `first_play` | lifetime accepted plays |
| `full_combo` / `perfect_play` / `s_grade` | the single event (one-shot) |
| `*_count` (full combos, perfects, S grades, songs played) | lifetime totals |
| `distinct_songs_count` / `distinct_artists_count` | discovery totals |
| `star_count` | total stars |
| `level_reached` | current level |
| `max_combo_reached` | the event's peak combo |

`first_publish` is **not** gameplay-driven (the artist/publish flow unlocks it);
the award engine skips it (`NON_GAMEPLAY_ACHIEVEMENT_CODES`).

---

## Challenges (daily / weekly, SPEC §9 retention)

Rotation is **pure, deterministic, server-time** driven
(`services/api/src/modules/challenges/rotation.ts`): a period key
(`YYYY-MM-DD` for daily, ISO `YYYY-Www` for weekly, both UTC) is hashed into a
fixed pool, so every client sees the same challenge for the same day/week without
trusting its own clock. No randomness → no gambling.

- **Daily** window = one UTC day; **weekly** = one ISO week (Mon 00:00 UTC).
- Progress counts only from accepted submissions, by kind: `play_songs`,
  `earn_stars`, `full_combos`, `perfect_plays`, `accurate_plays`
  (`params.min_accuracy`), `distinct_artists`, `score_total`.
- On completion the challenge grants `reward_xp` (folded into the award) and an
  optional cosmetic `reward_badge`. Completion fires once (the advance rule flags
  the target-crossing transition only).

`distinct_artists` needs per-window set tracking the store resolves
(`new_artist` fact); the pure rule credits it only when the store says the artist
is new within the window (conservative — never over-credits).

---

## Persistence (atomic + idempotent)

One SECURITY DEFINER RPC, `award_progression`
(`supabase/migrations/0008_progression_challenges.sql`), persists the whole award
in a single transaction, deduped by `submission_id` (ledger `progression_awards`).
Per the economy (0006) / ranked (0007) pattern, **all math is in TypeScript**; the
RPC only applies precomputed values: XP/stars as **deltas** (so a rare concurrent
award for one user cannot lose a grant), level/rank/totals from the authoritative
snapshot (single-writer-per-user in practice; self-heals on the next award), the
best per-chart star (`GREATEST`), achievement unlocks (dedupe by PK) and challenge
upserts. A re-fired submission re-applies nothing and returns the stored result.

## Endpoints

| Method | Path | Auth | Returns |
|---|---|---|---|
| GET | `/progression/me` | required | `ProgressionResponse` (self) |
| GET | `/progression/user/:id` | — | `ProgressionResponse` (public) |
| GET | `/achievements` | optional | `AchievementsResponse` (catalog + progress) |
| GET | `/challenges` | optional | `ChallengesResponse` (current daily + weekly) |

The public player profile keyed by handle is served by the **leaderboards**
module (`PlayerProfile`, which already embeds progression stats) — progression
exposes only the self + by-user-id reads to avoid duplicating handle resolution.

## Tests (SPEC §23)

- `packages/contracts/test/progression.test.ts` — level curve inverse, rank
  thresholds, star rule, accessibility intensity clamp.
- `services/api/src/modules/progression/award.test.ts` — XP shape, replay
  diminishing, level-up/rank-change, star delta.
- `services/api/src/modules/progression/service.test.ts` — the award hook end to
  end (idempotency, unlocks, challenge advance, bonus fold-in, accepted-only
  guard) against an in-memory store.
- `services/api/src/modules/achievements/rules.test.ts` — every unlock trigger.
- `services/api/src/modules/challenges/rotation.test.ts` — rotation determinism,
  UTC windows, advance/completion.
- `award_progression` RPC exercised against local Postgres (idempotency + the
  cross-table writes) during development.
