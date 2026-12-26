/**
 * CHALLENGE ROTATION (SPEC §9 retention) — PURE, deterministic, server-time
 * driven. The daily and weekly challenges are chosen by hashing a server-time
 * PERIOD KEY into a fixed pool, so every client sees the same challenge for the
 * same UTC day/week WITHOUT trusting its own clock (SPEC §9/§11 "by server
 * time"). No randomness, no gambling, no loot boxes — a fixed, inspectable
 * pool and a stable key (SPEC §9).
 *
 * Period keys:
 *   - daily  → `YYYY-MM-DD` (UTC).
 *   - weekly → `YYYY-Www`   (ISO week, Monday-based, UTC).
 */
import type { Challenge, ChallengeKind, ChallengePeriod } from "@songmoney/contracts";

/** A pool entry — a challenge template without its window/period_key. */
interface ChallengeTemplate {
  slug: string;
  kind: ChallengeKind;
  title: string;
  description: string;
  target: number;
  params?: Record<string, unknown>;
  reward_xp: number;
  reward_badge?: string | null;
}

/** The daily pool (lighter, single-session goals). */
export const DAILY_POOL: readonly ChallengeTemplate[] = [
  { slug: "daily_play_3", kind: "play_songs", title: "Warm Up", description: "Complete 3 ranked plays today.", target: 3, reward_xp: 100 },
  { slug: "daily_stars_5", kind: "earn_stars", title: "Star Hunt", description: "Earn 5 new stars today.", target: 5, reward_xp: 120 },
  { slug: "daily_fc_2", kind: "full_combos", title: "Keep It Together", description: "Land 2 full combos today.", target: 2, reward_xp: 120 },
  { slug: "daily_perfect_1", kind: "perfect_plays", title: "Nail It", description: "Land a perfect play today.", target: 1, reward_xp: 150 },
  { slug: "daily_accurate_3", kind: "accurate_plays", title: "Steady Hands", description: "Finish 3 plays at 90%+ accuracy.", target: 3, params: { min_accuracy: 0.9 }, reward_xp: 150 },
  { slug: "daily_artists_2", kind: "distinct_artists", title: "Shuffle", description: "Play songs from 2 different artists.", target: 2, reward_xp: 100 },
];

/** The weekly pool (community-scale goals). */
export const WEEKLY_POOL: readonly ChallengeTemplate[] = [
  { slug: "weekly_play_20", kind: "play_songs", title: "Regular Rotation", description: "Complete 20 ranked plays this week.", target: 20, reward_xp: 500, reward_badge: "weekly_dedication" },
  { slug: "weekly_stars_30", kind: "earn_stars", title: "Constellation", description: "Earn 30 new stars this week.", target: 30, reward_xp: 500, reward_badge: "weekly_stars" },
  { slug: "weekly_fc_10", kind: "full_combos", title: "Flow State", description: "Land 10 full combos this week.", target: 10, reward_xp: 500, reward_badge: "weekly_combo" },
  { slug: "weekly_accurate_15", kind: "accurate_plays", title: "Precision Week", description: "Finish 15 plays at 95%+ accuracy.", target: 15, params: { min_accuracy: 0.95 }, reward_xp: 600, reward_badge: "weekly_precision" },
  { slug: "weekly_artists_8", kind: "distinct_artists", title: "Deep Dive", description: "Play songs from 8 different artists this week.", target: 8, reward_xp: 500, reward_badge: "weekly_explorer" },
];

/** A tiny, stable string hash (FNV-1a 32-bit) for deterministic pool selection. */
export function hashKey(key: string): number {
  let h = 0x811c9dc5;
  for (let i = 0; i < key.length; i++) {
    h ^= key.charCodeAt(i);
    h = Math.imul(h, 0x01000193);
  }
  return h >>> 0;
}

/** UTC `YYYY-MM-DD` period key for a given instant. */
export function dailyKey(now: Date): string {
  return now.toISOString().slice(0, 10);
}

/** UTC start-of-day for a given instant. */
export function dayStart(now: Date): Date {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
}

/** ISO week (Monday-based) + year for a given instant. */
export function isoWeek(now: Date): { year: number; week: number } {
  // Copy to UTC midnight Thursday of the current week (ISO-8601 rule).
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const day = (d.getUTCDay() + 6) % 7; // Mon=0..Sun=6
  d.setUTCDate(d.getUTCDate() - day + 3);
  const firstThursday = new Date(Date.UTC(d.getUTCFullYear(), 0, 4));
  const firstDay = (firstThursday.getUTCDay() + 6) % 7;
  firstThursday.setUTCDate(firstThursday.getUTCDate() - firstDay + 3);
  const week = 1 + Math.round((d.getTime() - firstThursday.getTime()) / (7 * 86_400_000));
  return { year: d.getUTCFullYear(), week };
}

/** UTC `YYYY-Www` weekly period key. */
export function weeklyKey(now: Date): string {
  const { year, week } = isoWeek(now);
  return `${year}-W${String(week).padStart(2, "0")}`;
}

/** UTC Monday 00:00 that starts the ISO week containing `now`. */
export function weekStart(now: Date): Date {
  const d = dayStart(now);
  const day = (d.getUTCDay() + 6) % 7; // Mon=0
  d.setUTCDate(d.getUTCDate() - day);
  return d;
}

function materialize(
  tpl: ChallengeTemplate,
  period: ChallengePeriod,
  periodKey: string,
  startsAt: Date,
  endsAt: Date,
): Challenge {
  return {
    id: `${periodKey}:${tpl.slug}`,
    period,
    period_key: periodKey,
    kind: tpl.kind,
    title: tpl.title,
    description: tpl.description,
    target: tpl.target,
    params: tpl.params ?? {},
    reward_xp: tpl.reward_xp,
    reward_badge: tpl.reward_badge ?? null,
    starts_at: startsAt.toISOString(),
    ends_at: endsAt.toISOString(),
  };
}

/** The deterministic daily challenge for the UTC day containing `now`. */
export function dailyChallenge(now: Date): Challenge {
  const key = dailyKey(now);
  const tpl = DAILY_POOL[hashKey(`daily:${key}`) % DAILY_POOL.length]!;
  const start = dayStart(now);
  const end = new Date(start.getTime() + 86_400_000);
  return materialize(tpl, "daily", key, start, end);
}

/** The deterministic weekly challenge for the ISO week containing `now`. */
export function weeklyChallenge(now: Date): Challenge {
  const key = weeklyKey(now);
  const tpl = WEEKLY_POOL[hashKey(`weekly:${key}`) % WEEKLY_POOL.length]!;
  const start = weekStart(now);
  const end = new Date(start.getTime() + 7 * 86_400_000);
  return materialize(tpl, "weekly", key, start, end);
}

/** Both currently-active challenges for `now`. */
export function activeChallenges(now: Date): { daily: Challenge; weekly: Challenge } {
  return { daily: dailyChallenge(now), weekly: weeklyChallenge(now) };
}
