/**
 * Per-user rate limiting for the ranked pipeline (SPEC §16 "rate limiting";
 * docs/LEADERBOARDS.md §5). Covers BOTH gated actions of the integrity core:
 * opening a ranked session (`sessions`) and submitting a score (`scores`). It
 * lives in the `sessions` module because a session is the entry point of the
 * pipeline; the `scores` module imports the same limiter so the two gates share
 * one implementation and cannot drift.
 *
 * LIMITS ARE CONFIG, NOT CONSTANTS (SPEC §17 env-based config). The window and
 * caps come from the environment with modest, fail-closed defaults so an abuser
 * cannot flood either endpoint out of the box, while a legitimate player never
 * hits the ceiling in normal play.
 *
 * STORE SEAM / rootLevelNeed (NOW SHARED). Two implementations behind one port:
 *   * `createInMemoryRateLimiter` — an in-process fixed-window counter, used by
 *     the headless unit tests and as a single-instance fallback (SPEC §24
 *     labelled dev adapter). Synchronous.
 *   * `createPostgresRateLimiter` — the DURABLE, cross-instance fixed window
 *     backed by the `rate_limit_consume` RPC + `rate_limit_counters` table
 *     (supabase/migrations/0007_leaderboards.sql), so caps hold across API
 *     instances AND restarts (rootLevelNeed #3, SPEC §16 anti-abuse). The LIVE
 *     HTTP routes wire this one in (`postgresRankedRateLimiter`). Asynchronous.
 *
 * `consume` therefore returns `RateLimitDecision | Promise<RateLimitDecision>`:
 * the in-memory limiter answers synchronously (its unit test is unchanged), the
 * Postgres limiter returns a promise, and every CALLER `await`s the result — so
 * one await handles both and swapping the shared store in is a one-line wiring
 * change with no service edits.
 */
import { AppError, int, type EnvSource } from "@songmoney/shared";
import { createMiddleware } from "hono/factory";
import type { AppEnv } from "../../auth-middleware.js";
import { db } from "../../db.js";
import { logger } from "../../logger.js";
import { metrics } from "../../observability/metrics.js";

/** A single rate-limit rule: at most `limit` actions per rolling `windowMs`. */
export interface RateLimitRule {
  /** Max actions permitted inside one window. `<= 0` disables the limit. */
  readonly limit: number;
  /** Window length in milliseconds. `<= 0` disables the limit. */
  readonly windowMs: number;
}

/** The outcome of consuming one unit of a rule's budget. */
export interface RateLimitDecision {
  /** False when this action is over the limit. */
  readonly allowed: boolean;
  /** The rule's configured ceiling (echoed for client hints / telemetry). */
  readonly limit: number;
  /** Budget remaining in the current window after this action. */
  readonly remaining: number;
  /** Ms until the current window resets (0 when allowed). */
  readonly retryAfterMs: number;
}

/**
 * The limiter port. The in-memory adapter is synchronous + deterministic given
 * `now` (unit-tested headless); the Postgres adapter is asynchronous. Callers
 * `await` the result, which is correct for both a value and a promise.
 */
export interface RateLimiter {
  /**
   * Record one attempt for `key` under `rule` and decide if it is permitted.
   * `now` is injectable for the in-memory adapter's tests; the durable adapter
   * uses the DB clock and ignores it.
   */
  consume(key: string, rule: RateLimitRule, now?: number): RateLimitDecision | Promise<RateLimitDecision>;
}

/**
 * The in-memory adapter's narrower port: `consume` is SYNCHRONOUS (returns a
 * decision, not a promise). Assignable to `RateLimiter` (a value is a valid
 * union member), so services depend on `RateLimiter` and `await` either, while
 * the in-memory unit test keeps synchronous `.allowed` access.
 */
export interface SyncRateLimiter extends RateLimiter {
  consume(key: string, rule: RateLimitRule, now?: number): RateLimitDecision;
}

/**
 * In-process fixed-window limiter (the labelled dev / single-instance adapter).
 * A bucket resets the first time an attempt lands at or past its window end, so
 * memory is bounded by the number of distinct active keys and no background
 * sweeper is required. NOT shared across instances — see the store seam note.
 */
export function createInMemoryRateLimiter(): SyncRateLimiter {
  const buckets = new Map<string, { windowStart: number; count: number }>();
  return {
    consume(key, rule, now = Date.now()): RateLimitDecision {
      // A disabled rule is always allowed (explicit opt-out, e.g. in tests).
      if (rule.limit <= 0 || rule.windowMs <= 0) {
        return { allowed: true, limit: rule.limit, remaining: rule.limit, retryAfterMs: 0 };
      }
      const bucket = buckets.get(key);
      if (!bucket || now - bucket.windowStart >= rule.windowMs) {
        buckets.set(key, { windowStart: now, count: 1 });
        return { allowed: true, limit: rule.limit, remaining: rule.limit - 1, retryAfterMs: 0 };
      }
      if (bucket.count >= rule.limit) {
        return {
          allowed: false,
          limit: rule.limit,
          remaining: 0,
          retryAfterMs: bucket.windowStart + rule.windowMs - now,
        };
      }
      bucket.count += 1;
      return { allowed: true, limit: rule.limit, remaining: rule.limit - bucket.count, retryAfterMs: 0 };
    },
  };
}

/**
 * DURABLE, shared fixed-window limiter (the production adapter). Delegates the
 * read-modify-write to the `rate_limit_consume` SECURITY DEFINER RPC
 * (supabase/migrations/0007_leaderboards.sql) so the window + count live in one
 * `rate_limit_counters` row, shared across every API instance and surviving a
 * restart. The `now` arg is ignored — the DB's `clock_timestamp()` is the single
 * authoritative clock, so two instances cannot disagree on a window boundary.
 */
export function createPostgresRateLimiter(): RateLimiter {
  return {
    async consume(key, rule): Promise<RateLimitDecision> {
      if (rule.limit <= 0 || rule.windowMs <= 0) {
        return { allowed: true, limit: rule.limit, remaining: rule.limit, retryAfterMs: 0 };
      }
      const { data, error } = await db().rpc("rate_limit_consume", {
        p_key: key,
        p_limit: rule.limit,
        p_window_ms: rule.windowMs,
      });
      if (error) {
        throw new Error(`rate_limit_consume RPC failed: ${error.message}`);
      }
      const row = (data ?? {}) as { allowed?: boolean; limit?: number; remaining?: number; retry_after_ms?: number };
      return {
        allowed: row.allowed ?? false,
        limit: row.limit ?? rule.limit,
        remaining: row.remaining ?? 0,
        retryAfterMs: Number(row.retry_after_ms ?? 0),
      };
    },
  };
}

/** The two ranked-pipeline rules, read from config. */
export interface RankedRateLimits {
  /** Opening a ranked session (`POST /sessions`). Over-limit → 429 reject. */
  readonly session: RateLimitRule;
  /** Submitting a score (`POST /scores`). Over-limit → recorded + `rate_limited`. */
  readonly submission: RateLimitRule;
}

/**
 * Load the ranked rate limits from the environment (config, not constants).
 * Defaults are deliberately modest: a human opens a handful of sessions and
 * submits a handful of scores per minute, so these never bite normal play but
 * blunt scripted floods.
 */
export function loadRankedRateLimits(source: EnvSource = process.env): RankedRateLimits {
  return {
    session: {
      limit: int("RANKED_SESSION_RATE_LIMIT", 30, source),
      windowMs: int("RANKED_SESSION_RATE_WINDOW_MS", 60_000, source),
    },
    submission: {
      limit: int("SCORE_SUBMISSION_RATE_LIMIT", 60, source),
      windowMs: int("SCORE_SUBMISSION_RATE_WINDOW_MS", 60_000, source),
    },
  };
}

// --- Process-wide singletons (the default wiring both services use) ----------

let sharedLimiter: RateLimiter | null = null;
let sharedPgLimiter: RateLimiter | null = null;
let sharedLimits: RankedRateLimits | null = null;

/**
 * The in-process limiter (single-instance fallback / the services' positional
 * default so unit tests + the in-memory acceptance e2e stay DB-free). The LIVE
 * HTTP routes pass `postgresRankedRateLimiter()` instead (durable + shared).
 */
export function rankedRateLimiter(): RateLimiter {
  if (!sharedLimiter) sharedLimiter = createInMemoryRateLimiter();
  return sharedLimiter;
}

/** The durable, shared Postgres limiter — wired by the live session/score routes. */
export function postgresRankedRateLimiter(): RateLimiter {
  if (!sharedPgLimiter) sharedPgLimiter = createPostgresRateLimiter();
  return sharedPgLimiter;
}

/** The loaded-once ranked rate limits. */
export function rankedRateLimits(): RankedRateLimits {
  if (!sharedLimits) sharedLimits = loadRankedRateLimits();
  return sharedLimits;
}

/** Rate-limit bucket keys (kept here so both gates key the same way). */
export const rateLimitKeys = {
  session: (userId: string): string => `ranked:session:${userId}`,
  submission: (userId: string): string => `ranked:submit:${userId}`,
  /** Per-surface abuse-limit key (SPEC §19). `id` is a user id OR a client IP. */
  surface: (surface: string, id: string): string => `abuse:${surface}:${id}`,
};

// ============================================================================
// Abuse-prevention coverage (SPEC §19). The SAME durable Postgres fixed-window
// limiter now also guards the expensive / floodable surfaces beyond the ranked
// pipeline: auth (signup + passkey login — brute-force + costly WebAuthn),
// unlocks (token spend), uploads (expensive), and reports (report/takedown
// spam). Windows + caps are CONFIG (env), never constants — modest fail-closed
// defaults that never bite a human but blunt a scripted flood.
//
// Per-surface limits (defaults; all overridable via env):
//   | surface        | default cap / window | keyed by | env prefix           |
//   |----------------|----------------------|----------|----------------------|
//   | auth_signup    | 10 / 10 min          | client IP| AUTH_SIGNUP_RATE_*   |
//   | auth_login     | 20 / 5 min           | client IP| AUTH_LOGIN_RATE_*    |
//   | unlocks        | 60 / 1 min           | user id  | UNLOCK_RATE_*        |
//   | uploads        | 30 / 10 min          | user id  | UPLOAD_RATE_*        |
//   | reports        | 20 / 10 min          | user id  | REPORT_RATE_*        |
// ============================================================================

export type AbuseSurface = "auth_signup" | "auth_login" | "unlocks" | "uploads" | "reports";

export interface AbuseRateLimits {
  auth_signup: RateLimitRule;
  auth_login: RateLimitRule;
  unlocks: RateLimitRule;
  uploads: RateLimitRule;
  reports: RateLimitRule;
}

/** Load the per-surface abuse limits from the environment (config, not constants). */
export function loadAbuseRateLimits(source: EnvSource = process.env): AbuseRateLimits {
  return {
    auth_signup: {
      limit: int("AUTH_SIGNUP_RATE_LIMIT", 10, source),
      windowMs: int("AUTH_SIGNUP_RATE_WINDOW_MS", 600_000, source),
    },
    auth_login: {
      limit: int("AUTH_LOGIN_RATE_LIMIT", 20, source),
      windowMs: int("AUTH_LOGIN_RATE_WINDOW_MS", 300_000, source),
    },
    unlocks: {
      limit: int("UNLOCK_RATE_LIMIT", 60, source),
      windowMs: int("UNLOCK_RATE_WINDOW_MS", 60_000, source),
    },
    uploads: {
      limit: int("UPLOAD_RATE_LIMIT", 30, source),
      windowMs: int("UPLOAD_RATE_WINDOW_MS", 600_000, source),
    },
    reports: {
      limit: int("REPORT_RATE_LIMIT", 20, source),
      windowMs: int("REPORT_RATE_WINDOW_MS", 600_000, source),
    },
  };
}

let sharedAbuseLimits: AbuseRateLimits | null = null;
/** The loaded-once abuse limits. */
export function abuseRateLimits(): AbuseRateLimits {
  if (!sharedAbuseLimits) sharedAbuseLimits = loadAbuseRateLimits();
  return sharedAbuseLimits;
}

/** First hop of X-Forwarded-For, else a stable fallback (keeps anonymous surfaces keyable). */
export function clientIp(c: { req: { header: (k: string) => string | undefined } }): string {
  const fwd = c.req.header("x-forwarded-for");
  const first = fwd ? fwd.split(",")[0]?.trim() : undefined;
  return first || c.req.header("x-real-ip") || "unknown";
}

/**
 * Hono middleware: enforce a per-surface durable rate limit BEFORE the handler
 * runs. Over the limit → 429 `rate_limited` with a `Retry-After` header and a
 * `rate_limited_total{surface}` metric (SPEC §19 / docs/OBSERVABILITY.md). The
 * limiter + rule are injectable so route tests exercise the exact guard with the
 * in-memory limiter; the live routes use the shared durable Postgres limiter.
 */
export function rateLimitMiddleware(opts: {
  surface: AbuseSurface;
  rule: RateLimitRule;
  /** Build the bucket principal (a user id for authed surfaces, an IP otherwise). */
  key: (c: { req: { header: (k: string) => string | undefined }; get: (k: "auth") => { userId: string } | undefined }) => string;
  limiter?: RateLimiter;
}) {
  return createMiddleware<AppEnv>(async (c, next) => {
    const limiter = opts.limiter ?? postgresRankedRateLimiter();
    const decision = await limiter.consume(rateLimitKeys.surface(opts.surface, opts.key(c)), opts.rule);
    if (!decision.allowed) {
      const retryAfterSec = Math.ceil(decision.retryAfterMs / 1000);
      metrics().increment("rate_limited_total", 1, { surface: opts.surface });
      logger().warn("rate limited", { surface: opts.surface, retryAfterMs: decision.retryAfterMs });
      c.header("Retry-After", String(Math.max(1, retryAfterSec)));
      throw AppError.rateLimited(`Too many ${opts.surface.replace("_", " ")} requests — slow down`, {
        surface: opts.surface,
        retry_after_ms: decision.retryAfterMs,
      });
    }
    await next();
  });
}

/** Key a surface by the authenticated user id (for post-`requireAuth` routes). */
export function userKey(c: { get: (k: "auth") => { userId: string } | undefined }): string {
  return c.get("auth")?.userId ?? "anonymous";
}
