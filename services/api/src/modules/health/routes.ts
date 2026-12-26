/**
 * Health / observability endpoints (SPEC §21 phase-7 "monitoring"), mounted by
 * the folder auto-loader at `/health`:
 *
 *   GET /health/live     liveness  — process is up (never touches the DB)
 *   GET /health/ready    readiness — hard dependencies reachable (DB); 503 if not
 *   GET /health/metrics  metrics snapshot (JSON, or Prometheus with ?format=prometheus)
 *
 * The bare `GET /health` probe is served directly by the bootstrap
 * (src/index.ts); this module only adds the sub-paths, so the two never collide.
 *
 * This is the observability seam's HTTP surface. It is additive — it reads the
 * shared metrics sink and runs injectable readiness checks; it rewrites nothing.
 */
import { Hono } from "hono";
import type { AppEnv } from "../../auth-middleware.js";
import { readableMetrics } from "../../observability/metrics.js";
import {
  databaseReadinessCheck,
  runReadinessChecks,
  type ReadinessCheck,
} from "../../observability/readiness.js";

const BOOT_TIME = Date.now();

export interface HealthRouterOptions {
  /** Readiness checks to run for `/health/ready`. Default: the database probe. */
  checks?: ReadinessCheck[];
  /**
   * Optional bearer token guarding `/health/metrics`. When set (env
   * METRICS_TOKEN), a caller must send `Authorization: Bearer <token>`; when
   * unset (dev default) the endpoint is open — document the network ACL instead.
   */
  metricsToken?: string;
}

/** Build the health router. Factory form so tests can inject stub checks. */
export function createHealthRouter(options: HealthRouterOptions = {}): Hono<AppEnv> {
  const checks = options.checks ?? [databaseReadinessCheck()];
  const metricsToken = options.metricsToken ?? process.env.METRICS_TOKEN?.trim();
  const routes = new Hono<AppEnv>();

  // Liveness: cheap, dependency-free. If the event loop can answer this, the
  // process is alive. Used as a k8s/launchd liveness probe.
  routes.get("/live", (c) =>
    c.json({
      status: "ok",
      service: "api",
      check: "live",
      pid: process.pid,
      uptimeSeconds: Math.round((Date.now() - BOOT_TIME) / 1000),
      ts: new Date().toISOString(),
    }),
  );

  // Readiness: 200 only when every critical dependency is reachable, else 503.
  routes.get("/ready", async (c) => {
    const report = await runReadinessChecks(checks);
    return c.json({ status: report.ready ? "ready" : "not_ready", ...report }, report.ready ? 200 : 503);
  });

  // Metrics: the in-process snapshot (labelled dev collector). Operators that
  // wire a real forwarding sink get a 501 here with a pointer, rather than a
  // misleading empty body.
  routes.get("/metrics", (c) => {
    if (metricsToken) {
      const header = c.req.header("authorization") ?? "";
      const presented = /^Bearer\s+(.+)$/i.exec(header.trim())?.[1]?.trim();
      if (presented !== metricsToken) {
        return c.json({ error: { code: "unauthorized", message: "metrics token required", details: null } }, 401);
      }
    }
    const readable = readableMetrics();
    if (!readable) {
      return c.json(
        {
          status: "unavailable",
          detail:
            "The active metrics sink is a forwarding sink with no local snapshot. " +
            "Scrape your configured backend instead (see infrastructure/monitoring/README.md).",
        },
        501,
      );
    }
    const format = c.req.query("format");
    if (format === "prometheus" || format === "prom") {
      return c.text(readable.prometheus(), 200, { "content-type": "text/plain; version=0.0.4" });
    }
    return c.json(readable.snapshot());
  });

  return routes;
}

export default createHealthRouter();
