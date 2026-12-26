/**
 * CANONICAL SERVER-SIDE SCORE RECOMPUTE (SPEC §16, docs/SCORING.md).
 *
 * This is the one place the ranked score is produced. It replays the submitted
 * input events against a PUBLISHED chart and returns the authoritative score —
 * the client's own numbers are never trusted (SPEC §16). It is a PURE function
 * of `(chart, difficulty, input_events)` with no IO, so it is unit-tested
 * headless (SPEC §23 "score recomputation") and every build agent calls it.
 *
 * It MUST agree, judgment-for-judgment and point-for-point, with the Godot
 * `ScoreKeeper` (apps/game/scripts/scoring/score_keeper.gd) and `Judge`
 * (apps/game/scripts/judgment/judge.gd) under the model fixed in docs/SCORING.md:
 *
 *   - Windows (half-width ± ms): Perfect ≤ 25, Great ≤ 55, Good ≤ 95; a note
 *     unhit once song time passes t_ms + 140 is a Miss. Acceptance window = 95.
 *   - Weights: Perfect 1.0, Great 0.8, Good 0.5, Miss 0.0.
 *   - score = round( max_score · (0.9·acc_component + 0.1·combo_component) )
 *     with acc_component = Σweight / N, combo_component = Σ(run_len²) / N².
 *   - Grades on final accuracy: S ≥ .95, A ≥ .90, B ≥ .80, C ≥ .70, else D.
 *
 * The matching + ordering rules (how taps become an ordered judgment stream)
 * mirror `Judge` exactly and are documented in docs/LEADERBOARDS.md.
 */
import type { Chart, Difficulty, Grade, InputEvent, JudgmentCounts, ScoreRecomputeResult, SuspiciousReason } from "@songmoney/contracts";

// --- Model constants (mirror docs/SCORING.md + the Godot engine) -------------

/** Judgment windows, half-width ± ms (JudgmentWindows defaults). */
export const PERFECT_MS = 25;
export const GREAT_MS = 55;
export const GOOD_MS = 95;
export const MISS_MS = 140;
/** Widest window a tap consumes a note at all (= good_ms). */
export const HIT_WINDOW_MS = GOOD_MS;

export const WEIGHT_PERFECT = 1.0;
export const WEIGHT_GREAT = 0.8;
export const WEIGHT_GOOD = 0.5;
export const WEIGHT_MISS = 0.0;

export const ACC_WEIGHT = 0.9;
export const COMBO_WEIGHT = 0.1;

export const GRADE_S = 0.95;
export const GRADE_A = 0.9;
export const GRADE_B = 0.8;
export const GRADE_C = 0.7;

// --- Impossible-timing / anti-abuse bounds (docs/LEADERBOARDS.md) ------------

/** A tap earlier than this many ms before song start is impossible. */
export const START_TOLERANCE_MS = 2000;
/** A tap later than audio_duration_ms + this is impossible. */
export const END_TOLERANCE_MS = 2000;
/** Two taps in the SAME lane closer than this are physically impossible. */
export const MIN_SAME_LANE_INTERVAL_MS = 20;
/** Spam bound: taps may not exceed note_count·factor + const. */
export const INPUT_FLOOD_FACTOR = 4;
export const INPUT_FLOOD_CONST = 64;

/** One of the four scored judgments. */
export type Judgment = "perfect" | "great" | "good" | "miss";

/** A resolved note: its final judgment and the song-time it was resolved at. */
export interface ResolvedNote {
  note_index: number;
  judgment: Judgment;
  /** Resolution time: the tap time for a hit, or t_ms + MISS_MS for a miss. */
  resolution_ms: number;
}

/** Map an absolute timing error (ms) to a hit judgment (never a miss). */
export function judgeError(errMs: number): Exclude<Judgment, "miss"> | null {
  if (errMs <= PERFECT_MS) return "perfect";
  if (errMs <= GREAT_MS) return "great";
  if (errMs <= GOOD_MS) return "good";
  return null;
}

function weightOf(j: Judgment): number {
  switch (j) {
    case "perfect":
      return WEIGHT_PERFECT;
    case "great":
      return WEIGHT_GREAT;
    case "good":
      return WEIGHT_GOOD;
    case "miss":
      return WEIGHT_MISS;
  }
}

/** Letter grade for a final accuracy in 0..1 (SPEC §4). */
export function gradeForAccuracy(accuracy: number): Grade {
  if (accuracy >= GRADE_S) return "S";
  if (accuracy >= GRADE_A) return "A";
  if (accuracy >= GRADE_B) return "B";
  if (accuracy >= GRADE_C) return "C";
  return "D";
}

/**
 * Replay taps → the ordered judgment stream, mirroring `Judge` exactly.
 *
 * Taps are processed in ascending `t_ms` (the order a player produces them).
 * Each tap consumes the not-yet-finalized note in its lane with the SMALLEST
 * absolute timing error within the ±95 ms acceptance window (ties → the earlier
 * note, matching Judge's strict `err < best_err` ascending scan). Notes never
 * consumed are Misses. The returned list is ordered by RESOLUTION TIME — a hit
 * at its tap time, a miss at `t_ms + 140` — then by note index, which is the
 * order the live `ScoreKeeper` observed the events (docs/LEADERBOARDS.md).
 */
export function replay(chart: Chart): (taps: InputEvent[]) => ResolvedNote[] {
  // Per-lane note indices in ascending t_ms (chart.notes is globally sorted).
  const laneNotes = new Map<number, number[]>();
  chart.notes.forEach((n, i) => {
    const arr = laneNotes.get(n.lane) ?? [];
    arr.push(i);
    laneNotes.set(n.lane, arr);
  });

  return (taps: InputEvent[]): ResolvedNote[] => {
    const finalized = new Array<boolean>(chart.notes.length).fill(false);
    const resolved: ResolvedNote[] = [];

    const ordered = [...taps].sort((a, b) => a.t_ms - b.t_ms);
    for (const tap of ordered) {
      const candidates = laneNotes.get(tap.lane);
      if (!candidates) continue;
      let bestIndex = -1;
      let bestErr = Infinity;
      for (const ni of candidates) {
        if (finalized[ni]) continue;
        const nt = chart.notes[ni]!.t_ms;
        // Ascending: once a note sits beyond the window in the future, stop.
        if (nt - tap.t_ms > HIT_WINDOW_MS) break;
        const err = Math.abs(tap.t_ms - nt);
        if (err <= HIT_WINDOW_MS && err < bestErr) {
          bestErr = err;
          bestIndex = ni;
        }
      }
      if (bestIndex === -1) continue;
      const j = judgeError(bestErr);
      if (!j) continue;
      finalized[bestIndex] = true;
      resolved.push({ note_index: bestIndex, judgment: j, resolution_ms: tap.t_ms });
    }

    // Unconsumed notes → misses, resolved at t_ms + MISS_MS.
    chart.notes.forEach((n, i) => {
      if (!finalized[i]) {
        resolved.push({ note_index: i, judgment: "miss", resolution_ms: n.t_ms + MISS_MS });
      }
    });

    // Canonical order the ScoreKeeper observed: by resolution time, then index.
    resolved.sort((a, b) => a.resolution_ms - b.resolution_ms || a.note_index - b.note_index);
    return resolved;
  };
}

/** The numeric scoring fold over an ordered judgment stream (ScoreKeeper math). */
export function scoreFold(
  resolved: ResolvedNote[],
  noteCount: number,
  maxScore: number,
): Omit<ScoreRecomputeResult, "suspicious_reasons"> {
  const counts: JudgmentCounts = { perfect: 0, great: 0, good: 0, miss: 0 };
  let accSum = 0;
  let judged = 0;
  let combo = 0;
  let maxCombo = 0;
  let sumSqCompleted = 0;

  for (const r of resolved) {
    counts[r.judgment] += 1;
    judged += 1;
    if (r.judgment === "miss") {
      if (combo > 0) sumSqCompleted += combo * combo;
      combo = 0;
    } else {
      accSum += weightOf(r.judgment);
      combo += 1;
      if (combo > maxCombo) maxCombo = combo;
    }
  }

  const sumSq = sumSqCompleted + combo * combo;
  const accComponent = noteCount > 0 ? accSum / noteCount : 0;
  const comboComponent = noteCount > 0 ? sumSq / (noteCount * noteCount) : 0;
  const fraction = ACC_WEIGHT * accComponent + COMBO_WEIGHT * comboComponent;
  const score = noteCount > 0 && maxScore > 0 ? Math.round(maxScore * fraction) : 0;
  // Displayed/final accuracy = Σweight / judged (1.0 before any note is judged).
  const accuracy = judged > 0 ? accSum / judged : 1.0;

  return {
    score,
    accuracy,
    combo,
    max_combo: maxCombo,
    grade: gradeForAccuracy(accuracy),
    judgments: counts,
  };
}

/** Impossible-timing + spam heuristics derivable from (chart, events) alone. */
export function detectSuspicious(chart: Chart, taps: InputEvent[], counts: JudgmentCounts): SuspiciousReason[] {
  const reasons = new Set<SuspiciousReason>();

  const upper = chart.audio_duration_ms + END_TOLERANCE_MS;
  for (const t of taps) {
    if (t.t_ms < -START_TOLERANCE_MS || t.t_ms > upper) {
      reasons.add("input_out_of_bounds");
      break;
    }
  }

  // Superhuman same-lane double-taps.
  const byLane = new Map<number, number[]>();
  for (const t of taps) {
    const arr = byLane.get(t.lane) ?? [];
    arr.push(t.t_ms);
    byLane.set(t.lane, arr);
  }
  outer: for (const times of byLane.values()) {
    times.sort((a, b) => a - b);
    for (let i = 1; i < times.length; i++) {
      if (times[i]! - times[i - 1]! < MIN_SAME_LANE_INTERVAL_MS) {
        reasons.add("superhuman_tap_rate");
        break outer;
      }
    }
  }

  if (taps.length > chart.note_count * INPUT_FLOOD_FACTOR + INPUT_FLOOD_CONST) {
    reasons.add("input_flood");
  }

  if (counts.perfect + counts.great + counts.good > chart.note_count) {
    reasons.add("impossible_accuracy");
  }

  return [...reasons];
}

/**
 * THE canonical recompute entry point (SPEC §16). Pure: replays `input_events`
 * against the published `chart`, folds the ScoreKeeper math, and attaches the
 * timing/spam suspicious reasons. `difficulty` is the session's bound difficulty
 * and MUST equal `chart.difficulty` — a mismatch is a programming/binding error
 * (the caller resolves the chart from the session), surfaced here defensively.
 *
 * Service-layer reasons that need state beyond (chart, events) — `score_mismatch`
 * (vs the client claim) and `rate_limited` (vs user history) — are appended by
 * the scores service, not here (docs/LEADERBOARDS.md).
 */
export function recompute(chart: Chart, difficulty: Difficulty, inputEvents: InputEvent[]): ScoreRecomputeResult {
  if (chart.difficulty !== difficulty) {
    throw new Error(`recompute: chart.difficulty '${chart.difficulty}' !== bound difficulty '${difficulty}'`);
  }
  const resolved = replay(chart)(inputEvents);
  const folded = scoreFold(resolved, chart.note_count, chart.max_score);
  const suspicious_reasons = detectSuspicious(chart, inputEvents, folded.judgments);
  return { ...folded, suspicious_reasons };
}
