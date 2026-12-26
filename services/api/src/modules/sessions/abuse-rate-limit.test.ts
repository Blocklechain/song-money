/**
 * Abuse-coverage rate-limit middleware tests (SPEC §19). Proves the per-surface
 * durable limiter (reused from the ranked pipeline) blocks a flood with a 429 +
 * Retry-After, meters `rate_limited_total{surface}`, and keys independently — for
 * the AUTH surface (keyed by client IP) and the REPORTS surface (keyed by user).
 * Uses the synchronous in-memory limiter so the HTTP surface is exercised with
 * no DB (SPEC §24 labelled dev adapter).
 */
import { describe, it, expect, beforeEach } from "vitest";
import { Hono } from "hono";
import { AppError } from "@songmoney/shared";
import type { AppEnv } from "../../auth-middleware.js";
import { createInMemoryRateLimiter, rateLimitMiddleware, clientIp, userKey } from "./rate-limit.js";
import { initMetrics, createInMemoryMetricsSink, readableMetrics } from "../../observability/metrics.js";

const rule = { limit: 2, windowMs: 60_000 };

beforeEach(() => initMetrics(createInMemoryMetricsSink()));

/** Mirror the bootstrap's error envelope so AppError.status drives the response. */
function withErrorEnvelope(a: Hono<AppEnv>): Hono<AppEnv> {
  a.onError((e, c) => {
    const err = e instanceof AppError ? e : AppError.internal((e as Error).message);
    return c.json({ error: { code: err.code, message: err.message, details: err.details } }, err.status as 429);
  });
  return a;
}

describe("auth surface — keyed by client IP", () => {
  function app() {
    const limiter = createInMemoryRateLimiter();
    const a = new Hono<AppEnv>();
    a.post("/auth/signup", rateLimitMiddleware({ surface: "auth_signup", rule, key: clientIp, limiter }), (c) =>
      c.json({ ok: true }, 201),
    );
    return withErrorEnvelope(a);
  }

  it("allows up to the cap then 429s with Retry-After, per IP", async () => {
    const a = app();
    const h = { "x-forwarded-for": "9.9.9.9" };
    expect((await a.request("/auth/signup", { method: "POST", headers: h })).status).toBe(201);
    expect((await a.request("/auth/signup", { method: "POST", headers: h })).status).toBe(201);
    const blocked = await a.request("/auth/signup", { method: "POST", headers: h });
    expect(blocked.status).toBe(429);
    expect(Number(blocked.headers.get("retry-after"))).toBeGreaterThanOrEqual(1);
    const body = (await blocked.json()) as { error: { code: string; details: { surface: string } } };
    expect(body.error.code).toBe("rate_limited");
    expect(body.error.details.surface).toBe("auth_signup");

    // The metric was recorded.
    const counters = readableMetrics()!.snapshot().counters;
    expect(counters.find((x) => x.name === "rate_limited_total")!.value).toBeGreaterThanOrEqual(1);

    // A different IP has its own independent budget.
    const other = await a.request("/auth/signup", { method: "POST", headers: { "x-forwarded-for": "1.1.1.1" } });
    expect(other.status).toBe(201);
  });
});

describe("reports surface — keyed by user id", () => {
  function app(userId: string) {
    const limiter = createInMemoryRateLimiter();
    const a = new Hono<AppEnv>();
    // Stand in for requireAuth: attach the principal so userKey resolves.
    a.use("/reports", async (c, next) => {
      c.set("auth", { userId, email: undefined });
      await next();
    });
    a.post("/reports", rateLimitMiddleware({ surface: "reports", rule, key: userKey, limiter }), (c) =>
      c.json({ ok: true }, 201),
    );
    return withErrorEnvelope(a);
  }

  it("allows up to the cap then 429s for the same user", async () => {
    const a = app("user-1");
    expect((await a.request("/reports", { method: "POST" })).status).toBe(201);
    expect((await a.request("/reports", { method: "POST" })).status).toBe(201);
    const blocked = await a.request("/reports", { method: "POST" });
    expect(blocked.status).toBe(429);
    const body = (await blocked.json()) as { error: { details: { surface: string } } };
    expect(body.error.details.surface).toBe("reports");
  });

  it("is independent per user", async () => {
    // user-A exhausts their budget; user-B still gets through.
    const aApp = app("user-A");
    await aApp.request("/reports", { method: "POST" });
    await aApp.request("/reports", { method: "POST" });
    expect((await aApp.request("/reports", { method: "POST" })).status).toBe(429);

    const bApp = app("user-B");
    expect((await bApp.request("/reports", { method: "POST" })).status).toBe(201);
  });
});
