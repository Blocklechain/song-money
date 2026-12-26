/**
 * Readiness aggregation tests — critical vs non-critical checks, timeouts, and
 * a throwing check are all turned into a bounded, honest report.
 */
import { describe, it, expect } from "vitest";
import { runReadinessChecks, type ReadinessCheck } from "./readiness.js";

const ok = (name: string): ReadinessCheck => ({ name, run: async () => ({ ok: true }) });

describe("runReadinessChecks", () => {
  it("is ready when all critical checks pass", async () => {
    const r = await runReadinessChecks([ok("db"), ok("cache")]);
    expect(r.ready).toBe(true);
    expect(r.checks).toHaveLength(2);
    expect(r.checks.every((c) => c.ok)).toBe(true);
  });

  it("is not ready when a critical check fails", async () => {
    const r = await runReadinessChecks([
      ok("cache"),
      { name: "db", run: async () => ({ ok: false, detail: "conn refused" }) },
    ]);
    expect(r.ready).toBe(false);
    expect(r.checks.find((c) => c.name === "db")!.detail).toBe("conn refused");
  });

  it("stays ready when only a non-critical check fails", async () => {
    const r = await runReadinessChecks([
      ok("db"),
      { name: "storage", critical: false, run: async () => ({ ok: false }) },
    ]);
    expect(r.ready).toBe(true);
  });

  it("treats a thrown check as a failure", async () => {
    const r = await runReadinessChecks([
      {
        name: "db",
        run: async () => {
          throw new Error("boom");
        },
      },
    ]);
    expect(r.ready).toBe(false);
    expect(r.checks[0]!.detail).toContain("boom");
  });

  it("treats a hung check as a failure via the timeout", async () => {
    const r = await runReadinessChecks(
      [{ name: "db", run: () => new Promise(() => {}) }], // never resolves
      20,
    );
    expect(r.ready).toBe(false);
    expect(r.checks[0]!.detail).toContain("timed out");
  });
});
