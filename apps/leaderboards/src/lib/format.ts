/**
 * Pure presentation helpers. No IO, no React — unit-testable in isolation
 * (SPEC §23). The scoring *values* (score, accuracy, grade) are produced by the
 * server recompute (docs/SCORING.md); these only format them for display.
 */
import type { Difficulty } from "@songmoney/contracts";

/** Group a non-negative integer score with thin separators: 987654 → "987,654". */
export function formatScore(score: number): string {
  return Math.max(0, Math.round(score)).toLocaleString("en-US");
}

/**
 * Accuracy arrives as 0..1 (the canonical scale, docs/SCORING.md). Render as a
 * percentage with two decimals: 0.9512 → "95.12%".
 */
export function formatAccuracy(accuracy: number): string {
  const pct = Math.max(0, Math.min(1, accuracy)) * 100;
  return `${pct.toFixed(2)}%`;
}

/** Ordinal rank: 1 → "1st", 2 → "2nd", 3 → "3rd", 11 → "11th". */
export function formatRank(rank: number): string {
  const n = Math.max(0, Math.round(rank));
  const mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 13) return `${n}th`;
  switch (n % 10) {
    case 1:
      return `${n}st`;
    case 2:
      return `${n}nd`;
    case 3:
      return `${n}rd`;
    default:
      return `${n}th`;
  }
}

/** Human song duration from milliseconds: 215000 → "3:35". */
export function formatDuration(durationMs: number | null | undefined): string {
  if (durationMs == null || !Number.isFinite(durationMs) || durationMs < 0) return "—";
  const totalSeconds = Math.round(durationMs / 1000);
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  return `${minutes}:${seconds.toString().padStart(2, "0")}`;
}

const DIFFICULTY_LABELS: Record<Difficulty, string> = {
  easy: "Easy",
  medium: "Medium",
  hard: "Hard",
};

export function formatDifficulty(difficulty: Difficulty): string {
  return DIFFICULTY_LABELS[difficulty];
}

/** Relative-ish date for an ISO-8601 timestamp: a compact, locale-stable label. */
export function formatDate(iso: string | null | undefined): string {
  if (!iso) return "—";
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleDateString("en-US", { year: "numeric", month: "short", day: "numeric" });
}

/** A compact medal glyph for the podium (1–3), else empty. */
export function medalFor(rank: number): string {
  switch (rank) {
    case 1:
      return "🥇";
    case 2:
      return "🥈";
    case 3:
      return "🥉";
    default:
      return "";
  }
}
