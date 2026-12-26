/**
 * CHART FORMAT — the authoritative shape of a generated, immutable rhythm chart
 * (SPEC §6). This schema is the single source of truth; the Godot client
 * consumes a mirror (JSON schema / GDScript constants) and the Python
 * chart-worker mirrors it in pydantic. Any change here is a format change and
 * MUST bump `algorithm_version` / `chart_version` semantics (see CHART_FORMAT.md).
 */
import { z } from "zod";
import { ContentHash, Uuid } from "./common.js";

/** Fixed four-lane layout for portrait mobile (SPEC §4). */
export const LANE_COUNT = 4;

/** Difficulty tiers (SPEC §6). */
export const Difficulty = z.enum(["easy", "medium", "hard"]);
export type Difficulty = z.infer<typeof Difficulty>;

/**
 * Note kind. The launch gameplay is a four-lane tap system (SPEC §4). `hold`
 * is reserved for forward compatibility and is not emitted by algorithm v1.
 */
export const NoteKind = z.enum(["tap", "hold"]);
export type NoteKind = z.infer<typeof NoteKind>;

/** Lane index 0..3. */
export const LaneIndex = z.number().int().min(0).max(LANE_COUNT - 1);
export type LaneIndex = z.infer<typeof LaneIndex>;

/**
 * A single note event. `t_ms` is the hit time in milliseconds from the start of
 * the (already offset-corrected) audio. `d_ms` is the hold duration for `hold`
 * notes and is omitted/0 for taps.
 */
export const ChartNote = z.object({
  t_ms: z.number().int().min(0),
  lane: LaneIndex,
  kind: NoteKind,
  d_ms: z.number().int().min(0).optional(),
});
export type ChartNote = z.infer<typeof ChartNote>;

/**
 * A complete, versioned, immutable chart. Generated once on the server, cached,
 * and distributed as stored data. Never re-analyzed on device (SPEC §6).
 */
export const Chart = z
  .object({
    chart_id: Uuid,
    song_id: Uuid,
    difficulty: Difficulty,
    /** Generator algorithm identity, e.g. "1.0.0". Determinism key (SPEC §6). */
    algorithm_version: z.string().min(1).max(32),
    /** Monotonic per-(song,difficulty) publish version for competitive integrity. */
    chart_version: z.number().int().min(1),
    audio_duration_ms: z.number().int().min(1),
    /** Leading-silence / sync offset applied before note times (may be negative). */
    offset_ms: z.number().int(),
    /** Always 4 at launch; explicit so the client never assumes. */
    lanes: z.literal(LANE_COUNT),
    notes: z.array(ChartNote),
    /** Maximum achievable raw score for normalization (SPEC §4 scoring). */
    max_score: z.number().int().min(0),
    note_count: z.number().int().min(0),
    /** sha-256 over the canonical serialization; identity + cache key (SPEC §6). */
    content_hash: ContentHash,
  })
  .superRefine((chart, ctx) => {
    // Validity rules (SPEC §6) that cross fields — enforced here so a chart is
    // never accepted (server) or trusted (client) in an impossible state.
    if (chart.note_count !== chart.notes.length) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        path: ["note_count"],
        message: `note_count (${chart.note_count}) !== notes.length (${chart.notes.length})`,
      });
    }

    let previousT = -1;
    for (let i = 0; i < chart.notes.length; i++) {
      const note = chart.notes[i]!;
      // No notes outside audio duration.
      if (note.t_ms > chart.audio_duration_ms) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ["notes", i, "t_ms"],
          message: `note at ${note.t_ms}ms is past audio_duration_ms (${chart.audio_duration_ms})`,
        });
      }
      const end = note.t_ms + (note.d_ms ?? 0);
      if (end > chart.audio_duration_ms) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ["notes", i, "d_ms"],
          message: `hold note ends at ${end}ms, past audio_duration_ms (${chart.audio_duration_ms})`,
        });
      }
      // Notes must be time-sorted (enables streaming playback, no re-sort on device).
      if (note.t_ms < previousT) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ["notes", i, "t_ms"],
          message: `notes must be sorted by t_ms (index ${i} = ${note.t_ms} < previous ${previousT})`,
        });
      }
      previousT = note.t_ms;
    }

    // No unintended overlaps: at most one note per (t_ms, lane).
    const seen = new Set<string>();
    for (let i = 0; i < chart.notes.length; i++) {
      const note = chart.notes[i]!;
      const key = `${note.t_ms}:${note.lane}`;
      if (seen.has(key)) {
        ctx.addIssue({
          code: z.ZodIssueCode.custom,
          path: ["notes", i],
          message: `duplicate note at t_ms=${note.t_ms} lane=${note.lane}`,
        });
      }
      seen.add(key);
    }
  });
export type Chart = z.infer<typeof Chart>;

/** Lightweight chart reference (lists, leaderboards) without the note array. */
export const ChartSummary = z.object({
  chart_id: Uuid,
  song_id: Uuid,
  difficulty: Difficulty,
  algorithm_version: z.string(),
  chart_version: z.number().int().min(1),
  audio_duration_ms: z.number().int().min(1),
  max_score: z.number().int().min(0),
  note_count: z.number().int().min(0),
  content_hash: ContentHash,
});
export type ChartSummary = z.infer<typeof ChartSummary>;
