/**
 * Ranked gameplay SESSION contracts (SPEC §16 Competitive Integrity, Phase 4).
 *
 * A ranked session is opened BEFORE a song is played and binds a single
 * attempt to a specific `(user, song, difficulty, chart_version)` so the score
 * can later be recomputed server-side against the exact published chart the
 * player was scored on (SPEC §16: "authenticated gameplay sessions;
 * chart-version binding; song & difficulty binding; session identifiers").
 *
 * The session id is the join key for the one allowed `ScoreSubmission`
 * (`score_submissions.session_id` UNIQUE → duplicate-submission prevention).
 *
 * Additive: these compose existing contract primitives (Uuid, Difficulty,
 * ContentHash) and redefine nothing.
 */
import { z } from "zod";
import { ContentHash, IsoTimestamp, Uuid } from "../common.js";
import { Difficulty } from "../chart.js";

/** Lifecycle of a gameplay session. Mirrors `gameplay_sessions.status` CHECK. */
export const SessionStatus = z.enum(["open", "submitted", "invalid"]);
export type SessionStatus = z.infer<typeof SessionStatus>;

/**
 * POST /sessions — open a ranked session (SPEC §16). The client names the song,
 * the difficulty and the `chart_version` it intends to play. The server resolves
 * the CURRENT published chart for `(song_id, difficulty)` and REJECTS the start
 * (409 conflict) when `chart_version` is not the current published version — a
 * player is never scored against a chart version they did not actually play, and
 * a stale client is told to refresh (binding rule, see docs/LEADERBOARDS.md).
 */
export const RankedSessionStart = z.object({
  song_id: Uuid,
  difficulty: Difficulty,
  /** The published chart version the client is about to play (binding). */
  chart_version: z.number().int().min(1),
});
export type RankedSessionStart = z.infer<typeof RankedSessionStart>;

/**
 * The opened session. Carries the resolved chart identity so the client can
 * assert it is playing (and will be scored against) the exact chart bytes:
 * `chart_content_hash`, `note_count` and `max_score` all come from the published
 * chart the server pinned to this session, never from the client.
 */
export const RankedSession = z.object({
  session_id: Uuid,
  user_id: Uuid,
  song_id: Uuid,
  /** The specific published chart this session is pinned to (version binding). */
  chart_id: Uuid,
  difficulty: Difficulty,
  chart_version: z.number().int().min(1),
  /** sha-256 of the pinned chart; client verifies its cached chart matches. */
  chart_content_hash: ContentHash,
  note_count: z.number().int().min(0),
  max_score: z.number().int().min(0),
  /** A ranked session's score is eligible for the leaderboard; always true here. */
  ranked: z.literal(true),
  status: SessionStatus,
  started_at: IsoTimestamp,
  /** Authoritative server clock at open — anchors the session rate-limit window. */
  server_time: IsoTimestamp,
});
export type RankedSession = z.infer<typeof RankedSession>;
