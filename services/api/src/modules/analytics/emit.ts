/**
 * THE ANALYTICS EMIT SEAM (SPEC §12). The thin helper every OTHER module calls to
 * record ONE analytics occurrence as a SERVER-recorded fact. This is the Phase-6
 * equivalent of Phase 5's award-hook seam: the owning flow (catalog play/preview,
 * unlocks, scores/sessions, external-link clicks, profile views, campaign
 * participation) calls `emitAnalyticsEvent(...)` at the authoritative point; this
 * module NEVER edits those flows. The exact call sites are listed as rootLevelNeeds
 * in docs/PHASE6_SEAMS.md for the lead's integration pass.
 *
 * Guarantees:
 *  - The server stamps the acting `user_id` (from auth) and `occurred_at` (DB
 *    default). A caller passes the kind + subject ids + non-identifying props only.
 *    A client can never submit a count/total — analytics totals are computed from
 *    this raw stream, never trusted (SPEC §12).
 *  - FIRE-AND-FORGET: telemetry must never break the primary flow. On any failure
 *    we log and swallow (the caller's unlock/score/play still succeeds). The async
 *    aggregation job rolls these raw rows up later (SPEC §20 batch analytics).
 */
import type { AnalyticsEventInput } from "@songmoney/contracts";
import { AnalyticsEventInput as AnalyticsEventInputSchema } from "@songmoney/contracts";
import { db } from "../../db.js";
import { logger } from "../../logger.js";

/**
 * Record one analytics event. `actingUserId` is the authenticated principal at
 * the call site (or null for an anonymous surface). Returns whether the row was
 * written; never throws.
 */
export async function emitAnalyticsEvent(
  input: AnalyticsEventInput,
  actingUserId: string | null,
): Promise<boolean> {
  try {
    const e = AnalyticsEventInputSchema.parse(input);
    const { error } = await db()
      .from("analytics_events")
      .insert({
        event_type: e.kind,
        song_id: e.song_id,
        campaign_id: e.campaign_id,
        artist_id: e.artist_id,
        user_id: actingUserId,
        props: e.props,
        // occurred_at omitted → DB default now() (server-authoritative timestamp).
      });
    if (error) {
      logger().warn("analytics.emit failed (swallowed)", { kind: e.kind, error: error.message });
      return false;
    }
    return true;
  } catch (err) {
    logger().warn("analytics.emit threw (swallowed)", {
      error: err instanceof Error ? err.message : String(err),
    });
    return false;
  }
}

/**
 * Emit many events in one insert (SPEC §20 batch analytics). Same fire-and-forget
 * contract. Build agents batching a burst (e.g. a results screen) use this.
 */
export async function emitAnalyticsEvents(
  inputs: ReadonlyArray<AnalyticsEventInput>,
  actingUserId: string | null,
): Promise<number> {
  if (inputs.length === 0) return 0;
  try {
    const rows = inputs.map((raw) => {
      const e = AnalyticsEventInputSchema.parse(raw);
      return {
        event_type: e.kind,
        song_id: e.song_id,
        campaign_id: e.campaign_id,
        artist_id: e.artist_id,
        user_id: actingUserId,
        props: e.props,
      };
    });
    const { error, count } = await db()
      .from("analytics_events")
      .insert(rows, { count: "exact" });
    if (error) {
      logger().warn("analytics.emitBatch failed (swallowed)", { n: rows.length, error: error.message });
      return 0;
    }
    return count ?? rows.length;
  } catch (err) {
    logger().warn("analytics.emitBatch threw (swallowed)", {
      error: err instanceof Error ? err.message : String(err),
    });
    return 0;
  }
}
