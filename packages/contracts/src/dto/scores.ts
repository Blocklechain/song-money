/**
 * SCORE SUBMISSION + server-recompute contracts (SPEC §16, Phase 4).
 *
 * The leaderboard score is the SERVER-RECOMPUTED score obtained by replaying the
 * submitted input events against the PUBLISHED chart pinned to the session
 * (docs/SCORING.md, docs/LEADERBOARDS.md). The client-reported score is carried
 * only for comparison/telemetry and is NEVER trusted for ranking (SPEC §16).
 *
 * The scoring model (windows, weights, accuracy/combo split, grades) is the
 * canonical one in docs/SCORING.md, implemented identically by the Godot
 * `ScoreKeeper` (apps/game/scripts/scoring/score_keeper.gd) and the server
 * recompute (`services/api/src/modules/scores/recompute.ts`).
 *
 * Additive: composes Uuid/IsoTimestamp, Difficulty and LaneIndex; redefines
 * nothing.
 */
import { z } from "zod";
import { Grade, IsoTimestamp, Uuid } from "../common.js";
import { Difficulty, LaneIndex } from "../chart.js";
import { ProgressionAwardResult } from "./progression.js";

/**
 * The COMPACT, replayable record of one player tap (SPEC §20 "keep it small").
 * A ranked submission is just the ordered list of taps; the server derives every
 * judgment by matching taps to chart notes, so no per-note or per-judgment data
 * is trusted from the client.
 *
 *  - `lane`  — 0..3, the tapped lane.
 *  - `t_ms`  — the tap time in Conductor song-time (ms), already offset- and
 *              calibration-compensated by the client clock (SPEC §5). Integer;
 *              may be slightly negative for a tap just before the first beat.
 *
 * Two integers per tap keeps a full song's event log a few KB.
 */
export const InputEvent = z.object({
  lane: LaneIndex,
  t_ms: z.number().int(),
});
export type InputEvent = z.infer<typeof InputEvent>;

/** Max taps accepted in one submission (payload bound / spam guard, SPEC §20). */
export const MAX_INPUT_EVENTS = 50_000;

/**
 * Letter grade D..S (SPEC §4). Mirrors the `score_submissions.grade` CHECK.
 * Defined in `../common.js` (a leaf module) and re-exported here for back-compat;
 * the definition moved so scores → progression can be acyclic (the submission
 * response now embeds the progression award).
 */
export { Grade };

/** Per-judgment tallies (SPEC §4). Mirrors `score_submissions.judgment_counts`. */
export const JudgmentCounts = z.object({
  perfect: z.number().int().min(0),
  great: z.number().int().min(0),
  good: z.number().int().min(0),
  miss: z.number().int().min(0),
});
export type JudgmentCounts = z.infer<typeof JudgmentCounts>;

/**
 * The client's own computed result (SPEC §16). Submitted for COMPARISON ONLY —
 * the server recomputes authoritatively and a large divergence raises a
 * suspicious-score flag (`score_mismatch`). `accuracy` is 0..1 (the local
 * ScoreKeeper scale), matching the recompute output.
 */
export const ClientReportedScore = z.object({
  score: z.number().int().min(0),
  accuracy: z.number().min(0).max(1),
  max_combo: z.number().int().min(0),
  grade: Grade,
  full_combo: z.boolean().default(false),
  perfect_play: z.boolean().default(false),
  judgment_counts: JudgmentCounts.optional(),
});
export type ClientReportedScore = z.infer<typeof ClientReportedScore>;

/**
 * POST /scores — submit the one allowed result for a ranked session. The server
 * loads the session's pinned chart, replays `input_events`, and stores the
 * authoritative recomputed score (SPEC §16). Re-submitting a session is rejected
 * (dedupe via `score_submissions.session_id` UNIQUE).
 */
export const ScoreSubmission = z.object({
  session_id: Uuid,
  input_events: z.array(InputEvent).max(MAX_INPUT_EVENTS),
  client_reported: ClientReportedScore,
});
export type ScoreSubmission = z.infer<typeof ScoreSubmission>;

/**
 * Reasons the server flagged a submission as suspicious (SPEC §16). A flagged
 * submission is still recorded (score recomputed from events) but is HIDDEN from
 * rankings pending moderation (docs/LEADERBOARDS.md).
 *
 *  - `input_out_of_bounds`   — a tap before the song start tolerance or past the
 *                              audio end + window (impossible timing).
 *  - `superhuman_tap_rate`   — two taps in one lane closer than a human can
 *                              physically tap (impossible timing).
 *  - `input_flood`           — far more taps than the chart could justify (spam).
 *  - `score_mismatch`        — client-reported score diverges from the recompute
 *                              beyond tolerance (tampering / version skew).
 *  - `impossible_accuracy`   — more perfect-judged notes than notes in the chart.
 *  - `rate_limited`          — submissions from this user exceeded the configured
 *                              rate (recorded for review, not silently dropped).
 */
export const SuspiciousReason = z.enum([
  "input_out_of_bounds",
  "superhuman_tap_rate",
  "input_flood",
  "score_mismatch",
  "impossible_accuracy",
  "rate_limited",
]);
export type SuspiciousReason = z.infer<typeof SuspiciousReason>;

/**
 * THE CANONICAL SERVER-RECOMPUTE OUTPUT (SPEC §16, docs/SCORING.md). Produced by
 * the pure function `recompute(chart, difficulty, input_events)`; every build
 * agent depends on this exact shape. `accuracy` is 0..1; `grade` is keyed to the
 * final accuracy; `combo` is the final combo-run length and `max_combo` its peak
 * (both exposed per the recompute signature). `suspicious_reasons` is empty for a
 * clean play.
 */
export const ScoreRecomputeResult = z.object({
  score: z.number().int().min(0),
  accuracy: z.number().min(0).max(1),
  combo: z.number().int().min(0),
  max_combo: z.number().int().min(0),
  grade: Grade,
  judgments: JudgmentCounts,
  suspicious_reasons: z.array(SuspiciousReason),
});
export type ScoreRecomputeResult = z.infer<typeof ScoreRecomputeResult>;

/** Whether a recorded submission is eligible for ranking. */
export const SubmissionOutcome = z.enum(["accepted", "flagged"]);
export type SubmissionOutcome = z.infer<typeof SubmissionOutcome>;

/**
 * POST /scores response. The AUTHORITATIVE recomputed result plus its ranking
 * disposition. `outcome` is `accepted` when clean (visible on the leaderboard)
 * or `flagged` when a suspicious reason fired (recorded, hidden pending review).
 * `rank` is the 1-based global/chart position for an accepted personal best, or
 * null when flagged or not a personal best.
 */
export const SubmissionResult = z.object({
  submission_id: Uuid,
  session_id: Uuid,
  outcome: SubmissionOutcome,
  score: z.number().int().min(0),
  accuracy: z.number().min(0).max(1),
  grade: Grade,
  max_combo: z.number().int().min(0),
  full_combo: z.boolean(),
  perfect_play: z.boolean(),
  judgment_counts: JudgmentCounts,
  /** 1-based rank on the chart leaderboard when accepted + a personal best. */
  rank: z.number().int().min(1).nullable().default(null),
  /** True when this submission beat the player's previous best on this chart. */
  personal_best: z.boolean().default(false),
  suspicious_reasons: z.array(SuspiciousReason),
  created_at: IsoTimestamp,
  /**
   * The SERVER-DECIDED progression award for this submission (SPEC §9/§16),
   * present ONLY on an accepted submission once the award hook has fired — the
   * client animates it on the results screen but never computes it. Absent on a
   * flagged/duplicate submission, or when the award could not be applied (the
   * score still stands; a retry re-fires the idempotent award).
   */
  progression_award: ProgressionAwardResult.optional(),
});
export type SubmissionResult = z.infer<typeof SubmissionResult>;

/**
 * GET /scores/:submission_id/share — the public, read-only shape behind a
 * shareable result URL (SPEC §21 Phase 4 "shareable results"). Only
 * accepted (non-flagged) submissions of published songs are shareable. Carries
 * enough context for a social-preview card and a deep link back into the game.
 */
export const ShareableResult = z.object({
  submission_id: Uuid,
  song_id: Uuid,
  song_title: z.string(),
  artist_name: z.string(),
  difficulty: Difficulty,
  chart_version: z.number().int().min(1),
  user_handle: z.string(),
  score: z.number().int().min(0),
  accuracy: z.number().min(0).max(1),
  grade: Grade,
  max_combo: z.number().int().min(0),
  full_combo: z.boolean(),
  perfect_play: z.boolean(),
  rank: z.number().int().min(1).nullable().default(null),
  achieved_at: IsoTimestamp,
  /** Canonical public path on the leaderboard website (e.g. `/r/<id>`). */
  share_path: z.string(),
});
export type ShareableResult = z.infer<typeof ShareableResult>;
