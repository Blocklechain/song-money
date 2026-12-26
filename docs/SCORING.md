# Scoring — song.money Rhythm

> **Finalized in Phase 2 (Playable Core).** The judgment windows, score weights,
> accuracy/combo split, and grade thresholds below are the model actually
> implemented by `apps/game/scripts/scoring/score_keeper.gd` and
> `apps/game/scripts/core/judgment_windows.gd`, and exercised by `score_test.gd`,
> `judgment_windows_test.gd` and the acceptance playthrough (SPEC §23). The
> framing and fixed invariants the foundation depends on are preserved below.

## Fixed invariants (do not change without a format bump)

These are relied on by `packages/contracts` and the data model now:

- **Judgments:** `Perfect / Great / Good / Miss` (SPEC §4). Windows are
  configurable, documented, and consistent across charts.
- **`max_score`** is stored on every chart (`Chart.max_score`) and is the
  denominator for **normalized** comparison across performances of the same
  chart (SPEC §4). Scoring must be deterministic given the judged events.
- **Grades:** `D → S`, plus a distinct **perfect-play** designation (SPEC §4).
  Stored on `score_submissions.grade` + a `perfect_play` flag.
- **Score factors:** judgment quality, accuracy, combo, full-combo and
  perfect-play bonuses (SPEC §4). Scores are normalized so two players on the
  same `chart_id` are directly comparable.
- **Server authority:** ranked scores are **recomputed server-side** from
  submitted gameplay events against the published chart; the client score is
  never trusted (SPEC §16). One submission per session
  (`score_submissions.session_id` UNIQUE).

## Timing (SPEC §5) — tested independently of rendering

The authoritative music clock is the audio playback position (not frame time).
The scoring/judgment engine consumes input timestamps and chart times in a pure
function so it can be unit-tested without a renderer (SPEC §23). `offset_ms` and
device calibration are applied before judgment.

## Finalized Phase-2 model (as implemented)

### Judgment windows (`JudgmentWindows`, half-width ± ms around the exact note time)

Timing error is `|input_time_ms − note_time_ms|` **after** offset + calibration
compensation. Windows are nested, ascending, symmetric, and configurable (an
exported Resource) but documented so leaderboards compare like with like.

| Judgment | Window |
|---|---|
| Perfect | ≤ **25 ms** |
| Great | ≤ **55 ms** |
| Good | ≤ **95 ms** |
| Miss | error > Good, **or** a note still unhit once song time passes `t_ms + 140 ms` |

`hit_window_ms()` (the widest window a tap consumes a note at all) = `good_ms`
(95 ms). A tap outside it judges `NONE` and consumes nothing.

### Per-judgment quality weight

Feeds both the displayed accuracy and the accuracy score component:

| Judgment | Weight |
|---|---|
| Perfect | **1.0** |
| Great | **0.8** |
| Good | **0.5** |
| Miss | **0.0** |

### Normalized score

`chart.max_score` is a fixed per-chart ceiling (**1,000,000** for any non-empty
chart) and is the denominator, so the model never depends on note count and
cannot diverge from the server denominator. Let `N = chart.note_count` and, over
the judged events so far:

```
acc_sum         = Σ weight(judgment)                       # Perfect 1.0 … Miss 0.0
sum_sq          = _sum_sq_completed + combo²               # Σ (length of each maximal unbroken run)²
acc_component   = acc_sum / N                              # → 1.0 iff every note Perfect
combo_component = sum_sq / N²                              # → 1.0 iff one unbroken run of length N (full combo)
score           = round( max_score · (ACC_WEIGHT·acc_component + COMBO_WEIGHT·combo_component) )
```

- **`ACC_WEIGHT = 0.9`**, **`COMBO_WEIGHT = 0.1`** (sum to 1.0, so a flawless
  full-combo play earns exactly `max_score`).
- The combo term is a **sum of squares of run lengths**: a break costs more than
  the single missed note because it also squares-shortens the broken run — this
  rewards consistency / full combos while staying bounded in `[0, max_score]`.
- Score accumulates monotonically as hits land because the denominators are the
  whole-song totals (`N`, `N²`), not the notes seen so far.

### Displayed accuracy

`accuracy = acc_sum / judged_so_far` (0..1), equal to `acc_component` only once
every note is judged. `1.0` before any note is judged.

### Grades (keyed to current/final accuracy, descending)

| Grade | Final accuracy |
|---|---|
| **S** | ≥ 0.95 |
| **A** | ≥ 0.90 |
| **B** | ≥ 0.80 |
| **C** | ≥ 0.70 |
| **D** | < 0.70 |

- **Full combo** — at least one note judged and **zero** misses.
- **Perfect play** — at least one note judged and **every** one a Perfect (a
  distinct designation shown alongside the grade; a perfect play is always grade
  S with 100% accuracy).

### Still server-side (SPEC §16)

The canonical server recomputation algorithm and its gameplay-event encoding are
owned by the net/leaderboard layer (Phase 3+). The client score above is the
local/presentational mirror; ranked scores are recomputed server-side from the
submitted events and the client value is never trusted.
