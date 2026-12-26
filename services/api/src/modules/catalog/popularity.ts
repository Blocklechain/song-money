/**
 * PURE popularity + trending derivation (SPEC §8). Produces the BOUNDED, non-
 * gameable indicator surfaced on catalog cards from LEGITIMATE signals (unique
 * players, recent plays, completion rate) — never raw request counts.
 *
 * The signals are computed from authenticated gameplay (`gameplay_sessions`)
 * and server-validated score submissions (`score_submissions`), aggregated by
 * `aggregateEngagement` below. Anti-manipulation posture (SPEC §8, §16):
 *   - ranking leans on UNIQUE PLAYERS and COMPLETION quality (both costly to
 *     fake) and only log-dampened play volume, so a single account replaying a
 *     song, or a burst of starts, cannot dominate;
 *   - a "play" is a real gameplay session, never a catalog view / request hit;
 *   - a "completed play" is a submitted (validated) session, not a started one.
 * When a song has no gameplay yet the indicator degrades, NOT silently, to a
 * recency-based "new/rising" signal (see `tierFor`).
 */
import type { PopularityIndicator, PopularityTier } from "@songmoney/contracts";

export interface PopularitySignals {
  uniquePlayers: number;
  recentPlays: number;
  /** 0..1 fraction of started plays that completed. */
  completionRate: number;
  /** Age of the publication in days (for the recency fallback). */
  ageDays: number;
}

/**
 * Aggregated legitimate engagement for one song. `completedPlays` drives
 * `most_played`; the rest feed the composite indicator and `trending`.
 */
export interface EngagementStats {
  /** Distinct authenticated players who have a gameplay session. */
  uniquePlayers: number;
  /** Gameplay sessions started within the recent window. */
  recentPlays: number;
  /** Server-validated completed plays (score submissions), all time. */
  completedPlays: number;
  /** All gameplay sessions, all time. */
  totalPlays: number;
  /** completedPlays / totalPlays, clamped to 0..1. */
  completionRate: number;
}

/** A gameplay session row (subset) as read for engagement aggregation. */
export interface EngagementSession {
  song_id: string;
  user_id: string;
  started_at: string;
}

/** A score submission row (subset) — one completed, validated play. */
export interface EngagementSubmission {
  song_id: string;
}

export function emptyEngagement(): EngagementStats {
  return { uniquePlayers: 0, recentPlays: 0, completedPlays: 0, totalPlays: 0, completionRate: 0 };
}

function clamp(n: number, lo: number, hi: number): number {
  return Math.max(lo, Math.min(hi, n));
}

const DAY_MS = 86_400_000;

/**
 * PURE aggregation of raw gameplay/score rows into per-song `EngagementStats`.
 * Counts DISTINCT players (not sessions) for `uniquePlayers`; a completed play
 * is a score submission (validated), never merely a started session.
 */
export function aggregateEngagement(
  songIds: string[],
  sessions: EngagementSession[],
  submissions: EngagementSubmission[],
  now: number,
  recentWindowDays = 30,
): Map<string, EngagementStats> {
  const windowStart = now - recentWindowDays * DAY_MS;
  const players = new Map<string, Set<string>>();
  const total = new Map<string, number>();
  const recent = new Map<string, number>();
  const completed = new Map<string, number>();

  for (const id of songIds) {
    players.set(id, new Set());
    total.set(id, 0);
    recent.set(id, 0);
    completed.set(id, 0);
  }

  for (const s of sessions) {
    if (!players.has(s.song_id)) continue;
    players.get(s.song_id)!.add(s.user_id);
    total.set(s.song_id, total.get(s.song_id)! + 1);
    const ts = new Date(s.started_at).getTime();
    if (Number.isFinite(ts) && ts >= windowStart) recent.set(s.song_id, recent.get(s.song_id)! + 1);
  }
  for (const sub of submissions) {
    if (!completed.has(sub.song_id)) continue;
    completed.set(sub.song_id, completed.get(sub.song_id)! + 1);
  }

  const out = new Map<string, EngagementStats>();
  for (const id of songIds) {
    const totalPlays = total.get(id)!;
    const completedPlays = completed.get(id)!;
    out.set(id, {
      uniquePlayers: players.get(id)!.size,
      recentPlays: recent.get(id)!,
      completedPlays,
      totalPlays,
      completionRate: totalPlays > 0 ? clamp(completedPlays / totalPlays, 0, 1) : 0,
    });
  }
  return out;
}

/** Map aggregated stats + publication age onto the indicator's input signals. */
export function deriveSignals(stats: EngagementStats, ageDays: number): PopularitySignals {
  return {
    uniquePlayers: stats.uniquePlayers,
    recentPlays: stats.recentPlays,
    completionRate: stats.completionRate,
    ageDays,
  };
}

/**
 * PURE trending score (SPEC §8). Like the popularity composite but time-decayed
 * so recently-active songs rise and go stale, and with a small freshness floor
 * so a brand-new unplayed release still surfaces above an ancient unplayed one.
 * Not surfaced as a number to clients — it only orders the `trending` sort.
 */
export function trendingScore(stats: EngagementStats, ageDays: number): number {
  const recencyWeight = 1 / (1 + Math.max(0, ageDays) / 14); // ~halves every 14 days
  const engagement =
    Math.log10(stats.recentPlays + 1) * 20 +
    Math.log10(stats.uniquePlayers + 1) * 15 +
    clamp(stats.completionRate, 0, 1) * 10;
  const freshness = recencyWeight * 5;
  return engagement * recencyWeight + freshness;
}

function tierFor(score: number, ageDays: number): PopularityTier {
  if (score >= 70) return "hot";
  if (score >= 35) return "popular";
  if (score >= 10 || ageDays <= 14) return "rising";
  return "new";
}

/**
 * Composite 0–100 score. Weighted toward unique players and completion quality
 * (hard to fake) over recent-play volume. Log-dampened so a few whales or a
 * burst of replays cannot dominate the ranking.
 */
export function popularityIndicator(signals: PopularitySignals): PopularityIndicator {
  const players = Math.max(0, signals.uniquePlayers);
  const plays = Math.max(0, signals.recentPlays);
  const completion = clamp(signals.completionRate, 0, 1);

  const playerScore = Math.log10(players + 1) * 28; // ~0..~56 for 0..10k players
  const playScore = Math.log10(plays + 1) * 14; // ~0..~28 for 0..10k plays
  const qualityScore = completion * 16; // 0..16
  const score = Math.round(clamp(playerScore + playScore + qualityScore, 0, 100));

  return {
    tier: tierFor(score, signals.ageDays),
    score,
    unique_players: players,
  };
}
