/**
 * Readiness checks (SPEC §21 phase-7 "monitoring"). Liveness answers "is the
 * process up?"; readiness answers "can it serve traffic right now?" — i.e. are
 * its hard dependencies reachable. A load balancer / orchestrator polls
 * `/health/ready` and pulls an instance out of rotation on a non-200.
 *
 * Checks are INJECTABLE so the HTTP surface is unit-testable without a live DB:
 * the route passes the default {@link databaseReadinessCheck}; tests pass stubs.
 */
import { db } from "../db.js";

/** The result of one dependency check. */
export interface CheckResult {
  readonly ok: boolean;
  readonly detail?: string;
}

/** A named dependency probe. `critical` checks (default true) gate readiness. */
export interface ReadinessCheck {
  readonly name: string;
  readonly critical?: boolean;
  run(): Promise<CheckResult>;
}

/** The aggregate readiness verdict returned to the caller. */
export interface ReadinessReport {
  readonly ready: boolean;
  readonly checkedAt: string;
  readonly checks: ReadonlyArray<{
    name: string;
    ok: boolean;
    critical: boolean;
    durationMs: number;
    detail?: string;
  }>;
}

/** Run a check with a hard timeout so a hung dependency cannot wedge the probe. */
async function runWithTimeout(check: ReadinessCheck, timeoutMs: number): Promise<CheckResult> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const timeout = new Promise<CheckResult>((resolve) => {
    timer = setTimeout(() => resolve({ ok: false, detail: `timed out after ${timeoutMs}ms` }), timeoutMs);
  });
  try {
    return await Promise.race([check.run(), timeout]);
  } catch (e) {
    return { ok: false, detail: e instanceof Error ? e.message : String(e) };
  } finally {
    if (timer) clearTimeout(timer);
  }
}

/**
 * Run every check (concurrently) and aggregate. Readiness is false if ANY
 * critical check fails; non-critical checks are reported but do not gate.
 */
export async function runReadinessChecks(
  checks: ReadinessCheck[],
  timeoutMs = 2000,
): Promise<ReadinessReport> {
  const results = await Promise.all(
    checks.map(async (check) => {
      const start = performance.now();
      const res = await runWithTimeout(check, timeoutMs);
      return {
        name: check.name,
        ok: res.ok,
        critical: check.critical ?? true,
        durationMs: Math.round((performance.now() - start) * 1000) / 1000,
        detail: res.detail,
      };
    }),
  );
  const ready = results.every((r) => r.ok || !r.critical);
  return { ready, checkedAt: new Date().toISOString(), checks: results };
}

/**
 * Default DB probe: a cheap, read-only head query against a tiny table. It
 * exercises the real Supabase/Postgres path the request handlers use, so a
 * down gateway or unreachable DB correctly fails readiness (no synthetic
 * "all green" — SPEC §21 monitoring hard rule).
 */
export function databaseReadinessCheck(): ReadinessCheck {
  return {
    name: "database",
    critical: true,
    async run(): Promise<CheckResult> {
      const { error } = await db()
        .from("rate_limit_counters")
        .select("bucket_key", { head: true, count: "exact" })
        .limit(1);
      if (error) return { ok: false, detail: error.message };
      return { ok: true };
    },
  };
}
