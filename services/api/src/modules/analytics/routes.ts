/**
 * ARTIST ANALYTICS endpoints (SPEC §12), mounted at `/analytics`.
 *
 *   POST /analytics/events      record ONE occurrence (beacon; server stamps time+user)
 *   GET  /analytics/summary     aggregate metric tiles for a scope over a range (artist, owner)
 *   GET  /analytics/timeseries  metric time series for a scope over a range   (artist, owner)
 *   GET  /analytics/songs       per-song breakdown        (artist, owner) [build-agent seam]
 *   GET  /analytics/campaigns   per-campaign breakdown    (artist, owner) [build-agent seam]
 *
 * The ingest is the ONLY write and it records a single server-stamped fact — it
 * can never carry a count/total. Reads are owner-scoped (an artist sees only their
 * own song/campaign/artist analytics) and privacy-aggregated (SPEC §12). Raw
 * events are never exposed. Analytics is also EMITTED server-side from other flows
 * via `emit.ts` — those call sites are rootLevelNeeds (docs/PHASE6_SEAMS.md).
 */
import { Hono } from "hono";
import { z } from "zod";
import {
  AnalyticsMetricKind,
  AnalyticsScope,
  RecordAnalyticsEventRequest,
} from "@songmoney/contracts";
import type { AppEnv } from "../../auth-middleware.js";
import { getAuth, optionalAuth, requireAuth } from "../../auth-middleware.js";
import { validate, validateBody } from "../../validate.js";
import { requireArtistForUser } from "../artist/repo.js";
import {
  getCampaignBreakdown,
  getSongBreakdown,
  getSummary,
  getTimeSeries,
  recordEvent,
  recordEvents,
} from "./service.js";

const routes = new Hono<AppEnv>();

const DateStr = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, "expected YYYY-MM-DD");
const RangeQuery = z.object({
  scope: AnalyticsScope,
  scope_id: z.string().uuid(),
  from: DateStr,
  to: DateStr,
  granularity: z.enum(["day", "week", "month"]).default("day"),
});

/** POST /analytics/events — record one occurrence (optional auth). */
routes.post("/events", optionalAuth, async (c) => {
  const body = await validateBody(c, RecordAnalyticsEventRequest);
  const auth = c.get("auth");
  return c.json(await recordEvent(body, auth?.userId ?? null));
});

/**
 * POST /analytics/events/batch — record a burst of occurrences in one call (SPEC
 * §20 batch analytics). Identical events in the batch are de-duplicated server
 * side; the body never carries a count. Server stamps the acting user + time.
 */
const RecordAnalyticsEventsRequest = z.object({
  events: z.array(RecordAnalyticsEventRequest).min(1).max(500),
});
routes.post("/events/batch", optionalAuth, async (c) => {
  const body = await validateBody(c, RecordAnalyticsEventsRequest);
  const auth = c.get("auth");
  return c.json(await recordEvents(body.events, auth?.userId ?? null));
});

/** GET /analytics/summary — aggregate tiles (owner-scoped). */
routes.get("/summary", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const q = validate(RangeQuery, c.req.query());
  return c.json(
    await getSummary(
      { scope: q.scope, scope_id: q.scope_id, range: { from: q.from, to: q.to, granularity: q.granularity } },
      artist.id,
    ),
  );
});

/** GET /analytics/timeseries?metrics=a,b — metric time series (owner-scoped). */
routes.get("/timeseries", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const q = validate(RangeQuery, c.req.query());
  const metrics = validate(
    z.array(AnalyticsMetricKind).min(1).max(14),
    (c.req.query("metrics") ?? "").split(",").filter(Boolean),
  );
  return c.json(
    await getTimeSeries(
      {
        scope: q.scope,
        scope_id: q.scope_id,
        range: { from: q.from, to: q.to, granularity: q.granularity },
        metrics,
      },
      artist.id,
    ),
  );
});

/** GET /analytics/songs — per-song breakdown (owner-scoped). */
routes.get("/songs", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const q = validate(RangeQuery, c.req.query());
  return c.json(
    await getSongBreakdown(artist.id, {
      scope: q.scope,
      scope_id: q.scope_id,
      range: { from: q.from, to: q.to, granularity: q.granularity },
    }),
  );
});

/** GET /analytics/campaigns — per-campaign breakdown (owner-scoped). */
routes.get("/campaigns", requireAuth, async (c) => {
  const { userId } = getAuth(c);
  const artist = await requireArtistForUser(userId);
  const q = validate(RangeQuery, c.req.query());
  return c.json(
    await getCampaignBreakdown(artist.id, {
      scope: q.scope,
      scope_id: q.scope_id,
      range: { from: q.from, to: q.to, granularity: q.granularity },
    }),
  );
});

export default routes;
