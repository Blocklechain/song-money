/**
 * PURE submission decisions (SPEC §16). Everything the scores service decides
 * that is not the scoring fold itself: completion flags, the client-vs-server
 * score-mismatch check, accepted/flagged disposition, and the DB accuracy
 * conversion. No IO — unit-tested headless (SPEC §23).
 */
import type { JudgmentCounts, ScoreRecomputeResult, SubmissionOutcome, SuspiciousReason } from "@songmoney/contracts";

/**
 * Tolerance for the client-vs-server score comparison. The two models are
 * byte-identical (docs/SCORING.md), so legitimate drift is ~0; this catches
 * tampering / chart-version skew without punishing floating-point noise. Mismatch
 * when the gap exceeds BOTH an absolute floor and a relative fraction.
 */
export const SCORE_MISMATCH_ABS = 1000;
export const SCORE_MISMATCH_REL = 0.02;

/** Completion flags derived from the judgment tallies (mirror ScoreKeeper). */
export function deriveFlags(counts: JudgmentCounts): { full_combo: boolean; perfect_play: boolean } {
  const judged = counts.perfect + counts.great + counts.good + counts.miss;
  return {
    full_combo: judged > 0 && counts.miss === 0,
    perfect_play: judged > 0 && counts.perfect === judged,
  };
}

/** True when the client-reported score diverges from the server recompute. */
export function isScoreMismatch(serverScore: number, clientScore: number): boolean {
  const gap = Math.abs(serverScore - clientScore);
  return gap > SCORE_MISMATCH_ABS && gap > SCORE_MISMATCH_REL * serverScore;
}

/** Convert canonical 0..1 accuracy to the DB percentage form numeric(5,2). */
export function toAccuracyPct(accuracy: number): number {
  return Math.round(accuracy * 100 * 100) / 100;
}

/**
 * Fold the service-level suspicious reasons (`score_mismatch`, `rate_limited`)
 * into the recompute's timing/spam reasons, de-duplicated and stably ordered.
 */
export function mergeSuspicious(
  recomputeReasons: SuspiciousReason[],
  extra: SuspiciousReason[],
): SuspiciousReason[] {
  return [...new Set<SuspiciousReason>([...recomputeReasons, ...extra])];
}

/** Accepted (eligible for ranking) only when no suspicious reason fired. */
export function decideOutcome(reasons: SuspiciousReason[]): SubmissionOutcome {
  return reasons.length === 0 ? "accepted" : "flagged";
}

/**
 * Assemble the final disposition for a recompute result + the client's claim.
 * `rateLimited` is passed in by the service (it needs user submission history).
 */
export function disposition(
  result: ScoreRecomputeResult,
  clientScore: number,
  rateLimited: boolean,
): { outcome: SubmissionOutcome; suspicious_reasons: SuspiciousReason[]; full_combo: boolean; perfect_play: boolean } {
  const extra: SuspiciousReason[] = [];
  if (isScoreMismatch(result.score, clientScore)) extra.push("score_mismatch");
  if (rateLimited) extra.push("rate_limited");
  const suspicious_reasons = mergeSuspicious(result.suspicious_reasons, extra);
  const { full_combo, perfect_play } = deriveFlags(result.judgments);
  return { outcome: decideOutcome(suspicious_reasons), suspicious_reasons, full_combo, perfect_play };
}
