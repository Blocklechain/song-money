/**
 * Rate-limiter tests (SPEC §16 "rate limiting", §23). Pure + deterministic via
 * an injected clock: no timers, no DB. Locks the fixed-window semantics both the
 * session gate and the submission gate depend on, and that limits are read from
 * config (not hard-coded).
 */
import { describe, it, expect } from "vitest";
import { createInMemoryRateLimiter, loadRankedRateLimits, type RateLimitRule } from "./rate-limit.js";

const rule: RateLimitRule = { limit: 3, windowMs: 1000 };

describe("createInMemoryRateLimiter — fixed window (SPEC §16)", () => {
  it("allows up to the limit, then blocks within the window", () => {
    const rl = createInMemoryRateLimiter();
    expect(rl.consume("u", rule, 0).allowed).toBe(true);
    expect(rl.consume("u", rule, 100).allowed).toBe(true);
    const third = rl.consume("u", rule, 200);
    expect(third.allowed).toBe(true);
    expect(third.remaining).toBe(0);
    const blocked = rl.consume("u", rule, 300);
    expect(blocked.allowed).toBe(false);
    expect(blocked.retryAfterMs).toBe(700); // window end (1000) - now (300)
  });

  it("resets once the window elapses", () => {
    const rl = createInMemoryRateLimiter();
    rl.consume("u", rule, 0);
    rl.consume("u", rule, 10);
    rl.consume("u", rule, 20);
    expect(rl.consume("u", rule, 30).allowed).toBe(false);
    // At/after the window end a fresh bucket starts.
    expect(rl.consume("u", rule, 1000).allowed).toBe(true);
  });

  it("keys are independent (one user cannot exhaust another's budget)", () => {
    const rl = createInMemoryRateLimiter();
    rl.consume("a", rule, 0);
    rl.consume("a", rule, 0);
    rl.consume("a", rule, 0);
    expect(rl.consume("a", rule, 0).allowed).toBe(false);
    expect(rl.consume("b", rule, 0).allowed).toBe(true);
  });

  it("treats a non-positive limit or window as disabled (always allowed)", () => {
    const rl = createInMemoryRateLimiter();
    const disabled: RateLimitRule = { limit: 0, windowMs: 1000 };
    for (let i = 0; i < 100; i++) expect(rl.consume("u", disabled, i).allowed).toBe(true);
  });
});

describe("loadRankedRateLimits — config, not constants (SPEC §17)", () => {
  it("falls back to modest defaults with an empty environment", () => {
    const limits = loadRankedRateLimits({});
    expect(limits.session).toEqual({ limit: 30, windowMs: 60_000 });
    expect(limits.submission).toEqual({ limit: 60, windowMs: 60_000 });
  });

  it("reads overrides from the environment", () => {
    const limits = loadRankedRateLimits({
      RANKED_SESSION_RATE_LIMIT: "5",
      RANKED_SESSION_RATE_WINDOW_MS: "10000",
      SCORE_SUBMISSION_RATE_LIMIT: "7",
      SCORE_SUBMISSION_RATE_WINDOW_MS: "20000",
    });
    expect(limits.session).toEqual({ limit: 5, windowMs: 10_000 });
    expect(limits.submission).toEqual({ limit: 7, windowMs: 20_000 });
  });
});
