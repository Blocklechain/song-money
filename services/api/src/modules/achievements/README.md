# `achievements` module (SPEC §9)

The achievement catalog + per-player progress, mounted at `/achievements`.
Achievements are cosmetic/noncompetitive (SPEC §9 — no competitive advantage).
**Unlocks are granted only by the progression award hook** (the atomic
`award_progression` RPC); this module is read-only. Rules: `docs/PROGRESSION.md`.

## Endpoints

| Method | Path | Auth | Purpose |
|---|---|---|---|
| GET | `/achievements` | optional | Catalog + the caller's unlock/progress state |

Anonymous callers get the catalog with everything locked and progress zeroed; an
authenticated caller gets unlock timestamps + progress bars. Shapes:
`@songmoney/contracts` — `AchievementsResponse`, `AchievementProgress`,
`Achievement`, `AchievementUnlockKind`, `AchievementUnlock`.

## Layout

| File | Role |
|---|---|
| `routes.ts` | Hono router (optional auth) mounted at `/achievements`. |
| `service.ts` | Builds the catalog + per-player progress view. |
| `catalog.ts` | The canonical achievement definitions + unlock triggers (source of truth; mirrored by the 0008 seed). |
| `rules.ts` | PURE: `evaluateUnlocks` (award-time) + `progressValue` (read-time). |
| `store.ts` | `AchievementStore` seam + Supabase impl (unlock set + progression snapshot). |

## What is implemented

- The full catalog (`catalog.ts`) with per-definition `unlock_kind` + `threshold`
  + `reward_xp`, kept in step with the `achievements` seed in migration 0008.
- `evaluateUnlocks` — the pure trigger engine the progression award hook calls to
  decide which achievements unlock from a single accepted submission (tested in
  `rules.test.ts`).
- The read endpoint with progress bars.

## Notes for build agents

- `first_publish` is unlocked by the artist/publish subsystem, not gameplay
  (`NON_GAMEPLAY_ACHIEVEMENT_CODES`); wire that unlock from Phase 6.
- One-shot/per-play progress bars (e.g. `combo_500`) show `0/threshold` until
  unlocked; cumulative/level/star bars reflect live totals.
- To add an achievement: add it to `catalog.ts` AND the 0008 seed with the same
  `code`. The award engine picks it up automatically.
